-- =============================================================================
-- Migration: 20261109000001_rate_limiting_sec09.sql
-- Description: SEC-09 Step 02A: Server-Enforced Rate Limiting & Cooldown Protection.
--              - SEC09-F01: Family connection request abuse prevention.
--                * Global limit: Max 10 outgoing requests per user per rolling hour.
--                * Pair cooldown: 24-hour block between pair after cancellation or rejection.
--                * Atomic advisory lock on caller to eliminate concurrent race conditions.
--                * Dedicated private tracking table with RLS and privilege lockdown.
--              - SEC09-F02: Medical file access authorization and audit log exhaustion prevention.
--                * Authorization limit: Max 30 successful authorizations per caller per rolling 5 min.
--                * Audit trail protection: Evaluated prior to log_audit_event() call.
--                * Atomic advisory lock on caller to serialize concurrent access attempts.
--                * Scoped strictly to auth.uid(); unauthorized/invalid attempts do not count.
--                * Dedicated private tracking table with RLS and privilege lockdown.
--              - Strict SQLSTATE P0004 returned on rate limit/cooldown violations.
--              - Minimal hardened search_path = pg_catalog, pg_temp with full qualification.
--              - In-band opportunistic cleanup & service_role retention functions.
-- =============================================================================

-- =============================================================================
-- 1. SEC09-F01: Family Connection Request Rate Limiting & Cooldowns
-- =============================================================================

-- Private tracking table for outgoing connection requests
CREATE TABLE IF NOT EXISTS public.family_connection_request_attempts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  recipient_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  attempted_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

-- Index for efficient user rolling window lookups
CREATE INDEX IF NOT EXISTS idx_family_req_attempts_user_window
  ON public.family_connection_request_attempts(user_id, attempted_at DESC);

-- Enable Row Level Security and block all direct client access
ALTER TABLE public.family_connection_request_attempts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "no_direct_access_req_attempts" ON public.family_connection_request_attempts;
CREATE POLICY "no_direct_access_req_attempts"
  ON public.family_connection_request_attempts
  FOR ALL
  USING (false);

-- Revoke all direct privileges from PUBLIC, anon, and authenticated roles
REVOKE ALL ON TABLE public.family_connection_request_attempts FROM PUBLIC, anon, authenticated;

-- Composite B-tree index on public.family_connection_requests to accelerate 24-hour pair cooldown checks
CREATE INDEX IF NOT EXISTS idx_family_req_pair_cooldown
  ON public.family_connection_requests(sender_id, recipient_id, status, updated_at DESC);

-- Hardened RLS Policy: Prevent terminal-row updates and cooldown timestamp resets (SEC09-STEP-02C)
-- Restricts updates strictly to existing pending rows; once terminal (cancelled, rejected, accepted), rows are immutable
DROP POLICY IF EXISTS "requests_update_parties" ON public.family_connection_requests;
CREATE POLICY "requests_update_parties" ON public.family_connection_requests
FOR UPDATE
USING (
  status = 'pending' AND (
    auth.uid() = sender_id OR
    auth.uid() = recipient_id
  )
)
WITH CHECK (
  (auth.uid() = recipient_id AND status IN ('accepted', 'rejected')) OR
  (auth.uid() = sender_id AND status = 'cancelled')
);

-- Column-level update privilege lockdown: authenticated clients can only modify status
REVOKE UPDATE ON public.family_connection_requests FROM PUBLIC, anon, authenticated;
GRANT UPDATE (status) ON public.family_connection_requests TO authenticated;


-- Hardened Atomic Function: public.send_family_connection_request
CREATE OR REPLACE FUNCTION public.send_family_connection_request(
  p_recipient_nuroved_id text,
  p_relation text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_sender_id uuid;
  v_sender_profile record;
  v_recipient record;
  v_existing_connected boolean;
  v_existing_pending boolean;
  v_in_cooldown boolean;
  v_attempt_count integer;
  v_new_request record;
BEGIN
  -- 1. Authorization Guard: Require authenticated user session
  v_sender_id := auth.uid();
  IF v_sender_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  -- 2. Concurrency-Safe Serialization: Acquire transaction advisory lock on sender identity
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('family_request_' || v_sender_id::text, 0)
  );

  -- 3. In-band opportunistic cleanup of historical attempts older than 1 hour for this sender
  DELETE FROM public.family_connection_request_attempts
  WHERE user_id = v_sender_id
    AND attempted_at < (pg_catalog.clock_timestamp() - interval '1 hour');

  -- 4. Global Hourly Rate Limit: Maximum 10 outgoing requests per rolling 1 hour
  SELECT pg_catalog.count(*) INTO v_attempt_count
  FROM public.family_connection_request_attempts
  WHERE user_id = v_sender_id
    AND attempted_at >= (pg_catalog.clock_timestamp() - interval '1 hour');

  IF v_attempt_count >= 10 THEN
    RAISE EXCEPTION 'Rate limit exceeded: maximum 10 outgoing connection requests per hour'
      USING ERRCODE = 'P0004';
  END IF;

  -- 5. Parameter Validation
  IF p_relation IS NULL OR pg_catalog.btrim(p_relation) = '' THEN
    RAISE EXCEPTION 'Relation is required' USING ERRCODE = '22000';
  END IF;

  -- 6. Load sender profile
  SELECT p.id, p.name, p.photo_url INTO v_sender_profile
  FROM public.profiles p
  WHERE p.id = v_sender_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Sender profile not found' USING ERRCODE = 'P0002';
  END IF;

  -- 7. Lookup recipient via hardened exact canonical NuroVed ID lookup
  SELECT * INTO v_recipient
  FROM public.lookup_user_by_nuroved_id(p_recipient_nuroved_id);

  IF NOT FOUND OR v_recipient.user_id IS NULL THEN
    RAISE EXCEPTION 'Recipient user not found with ID: %', p_recipient_nuroved_id
      USING ERRCODE = 'P0002';
  END IF;

  -- 8. Self-request guard
  IF v_sender_id = v_recipient.user_id THEN
    RAISE EXCEPTION 'Cannot send connection request to yourself' USING ERRCODE = '22000';
  END IF;

  -- 9. 24-Hour Pair Cooldown Guard: Enforce cooldown after cancellation or rejection
  SELECT EXISTS (
    SELECT 1 FROM public.family_connection_requests fcr
    WHERE fcr.status IN ('cancelled', 'rejected')
      AND ((fcr.sender_id = v_sender_id AND fcr.recipient_id = v_recipient.user_id) OR
           (fcr.sender_id = v_recipient.user_id AND fcr.recipient_id = v_sender_id))
      AND fcr.updated_at >= (pg_catalog.clock_timestamp() - interval '24 hours')
  ) INTO v_in_cooldown;

  IF v_in_cooldown THEN
    RAISE EXCEPTION 'Pair cooldown active: connection requests with this user are blocked for 24 hours following cancellation or rejection'
      USING ERRCODE = 'P0004';
  END IF;

  -- 10. Already connected guard
  SELECT EXISTS (
    SELECT 1 FROM public.family_members fm
    WHERE fm.user_id = v_sender_id AND fm.member_user_id = v_recipient.user_id
  ) INTO v_existing_connected;

  IF v_existing_connected THEN
    RAISE EXCEPTION 'You are already connected with this user' USING ERRCODE = '23505';
  END IF;

  -- 11. Already pending request guard (either direction)
  SELECT EXISTS (
    SELECT 1 FROM public.family_connection_requests fcr
    WHERE fcr.status = 'pending'
      AND ((fcr.sender_id = v_sender_id AND fcr.recipient_id = v_recipient.user_id) OR
           (fcr.sender_id = v_recipient.user_id AND fcr.recipient_id = v_sender_id))
  ) INTO v_existing_pending;

  IF v_existing_pending THEN
    RAISE EXCEPTION 'A connection request is already pending with this user' USING ERRCODE = '23505';
  END IF;

  -- 12. Insert pending connection request
  INSERT INTO public.family_connection_requests (
    sender_id,
    sender_name,
    sender_nuroved_id,
    sender_photo_url,
    recipient_id,
    recipient_name,
    recipient_nuroved_id,
    relation,
    status
  )
  VALUES (
    v_sender_id,
    v_sender_profile.name,
    ('NV-' || pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(v_sender_id::text, '-', '')), 1, 4) || '-' ||
     pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(v_sender_id::text, '-', '')), 5, 4)),
    v_sender_profile.photo_url,
    v_recipient.user_id,
    v_recipient.display_name,
    v_recipient.nuroved_id,
    pg_catalog.btrim(p_relation),
    'pending'
  )
  RETURNING * INTO v_new_request;

  -- 13. Record valid outgoing request attempt in private tracking table
  INSERT INTO public.family_connection_request_attempts (
    user_id,
    recipient_id,
    attempted_at
  )
  VALUES (
    v_sender_id,
    v_recipient.user_id,
    pg_catalog.clock_timestamp()
  );

  RETURN pg_catalog.to_jsonb(v_new_request);
END;
$$;

-- Ownership & execution grants for send_family_connection_request
ALTER FUNCTION public.send_family_connection_request(text, text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.send_family_connection_request(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.send_family_connection_request(text, text) TO authenticated;


-- Administrative Retention Cleanup: Family Connection Request Attempts
CREATE OR REPLACE FUNCTION public.cleanup_expired_family_request_attempts()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_deleted integer;
BEGIN
  DELETE FROM public.family_connection_request_attempts
  WHERE attempted_at < (pg_catalog.clock_timestamp() - interval '2 hours');
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  RETURN v_deleted;
END;
$$;

ALTER FUNCTION public.cleanup_expired_family_request_attempts() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.cleanup_expired_family_request_attempts() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_expired_family_request_attempts() TO service_role;


-- =============================================================================
-- 2. SEC09-F02: Medical File Access Authorization & Audit Log Exhaustion Defense
-- =============================================================================

-- Private tracking table for medical file authorizations
CREATE TABLE IF NOT EXISTS public.medical_file_authorization_attempts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  record_id uuid NOT NULL,
  attempted_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

-- Index for efficient user rolling window lookups
CREATE INDEX IF NOT EXISTS idx_med_auth_attempts_user_window
  ON public.medical_file_authorization_attempts(user_id, attempted_at DESC);

-- Enable Row Level Security and block all direct client access
ALTER TABLE public.medical_file_authorization_attempts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "no_direct_access_med_auth_attempts" ON public.medical_file_authorization_attempts;
CREATE POLICY "no_direct_access_med_auth_attempts"
  ON public.medical_file_authorization_attempts
  FOR ALL
  USING (false);

-- Revoke all direct privileges from PUBLIC, anon, and authenticated roles
REVOKE ALL ON TABLE public.medical_file_authorization_attempts FROM PUBLIC, anon, authenticated;


-- Hardened Atomic Function: public.authorize_medical_file_access
CREATE OR REPLACE FUNCTION public.authorize_medical_file_access(
  p_record_id uuid
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_caller_id uuid;
  v_storage_path text;
  v_owner_id uuid;
  v_is_authorized boolean := false;
  v_auth_count integer;
BEGIN
  -- 1. Authorization Guard: Require authenticated user session
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Unauthenticated access denied' USING ERRCODE = '42501';
  END IF;

  -- 2. Concurrency-Safe Serialization: Acquire transaction advisory lock on caller identity
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('med_file_auth_' || v_caller_id::text, 0)
  );

  -- 3. In-band opportunistic cleanup of historical attempts older than 5 minutes for this caller
  DELETE FROM public.medical_file_authorization_attempts
  WHERE user_id = v_caller_id
    AND attempted_at < (pg_catalog.clock_timestamp() - interval '5 minutes');

  -- 4. Authorization Rate Limit Check: Max 30 authorizations per rolling 5 minutes
  SELECT pg_catalog.count(*) INTO v_auth_count
  FROM public.medical_file_authorization_attempts
  WHERE user_id = v_caller_id
    AND attempted_at >= (pg_catalog.clock_timestamp() - interval '5 minutes');

  IF v_auth_count >= 30 THEN
    RAISE EXCEPTION 'Rate limit exceeded: maximum 30 medical file authorizations per 5 minutes'
      USING ERRCODE = 'P0004';
  END IF;

  -- 5. Lookup record metadata
  SELECT user_id, storage_path INTO v_owner_id, v_storage_path
  FROM public.medical_records
  WHERE id = p_record_id AND deleted_at IS NULL;

  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Medical record not found or has been deleted' USING ERRCODE = 'P0002';
  END IF;

  -- 6. Check caller authorization: owner or active delegated grant
  IF v_owner_id = v_caller_id THEN
    v_is_authorized := true;
  ELSE
    v_is_authorized := public.has_active_grant(v_owner_id, v_caller_id, 'medical_records');
  END IF;

  IF NOT v_is_authorized THEN
    RAISE EXCEPTION 'Access forbidden: no active grant for medical records' USING ERRCODE = '42501';
  END IF;

  -- 7. Record authorized access in private tracking table
  INSERT INTO public.medical_file_authorization_attempts (
    user_id,
    record_id,
    attempted_at
  )
  VALUES (
    v_caller_id,
    p_record_id,
    pg_catalog.clock_timestamp()
  );

  -- 8. Log access event in append-only audit trail
  PERFORM public.log_audit_event(
    v_owner_id,
    'record_read',
    'medical_records',
    p_record_id,
    pg_catalog.jsonb_build_object('accessed_by', v_caller_id, 'storage_path', v_storage_path)
  );

  RETURN v_storage_path;
END;
$$;

-- Ownership & execution grants for authorize_medical_file_access
ALTER FUNCTION public.authorize_medical_file_access(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.authorize_medical_file_access(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.authorize_medical_file_access(uuid) TO authenticated;


-- Administrative Retention Cleanup: Medical File Authorization Attempts
CREATE OR REPLACE FUNCTION public.cleanup_expired_medical_file_authorization_attempts()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_deleted integer;
BEGIN
  DELETE FROM public.medical_file_authorization_attempts
  WHERE attempted_at < (pg_catalog.clock_timestamp() - interval '1 hour');
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  RETURN v_deleted;
END;
$$;

ALTER FUNCTION public.cleanup_expired_medical_file_authorization_attempts() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.cleanup_expired_medical_file_authorization_attempts() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_expired_medical_file_authorization_attempts() TO service_role;
