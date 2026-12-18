-- =============================================================================
-- Migration: 20261106000001_family_connections.sql
-- Description: Production-grade Family Care Connection schema, mutual consent,
--              atomic state transitions, RLS policies, and healthcare privacy isolation.
-- =============================================================================

-- 1. Extend public.family_members to link registered mutual accounts
ALTER TABLE public.family_members
  ADD COLUMN IF NOT EXISTS member_user_id uuid REFERENCES public.profiles(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS nuroved_id text;

-- Index to quickly look up linked registered member accounts
CREATE INDEX IF NOT EXISTS idx_family_members_member_user ON public.family_members(member_user_id);

-- Enforce mutual account uniqueness per user (cannot add the same registered user twice)
CREATE UNIQUE INDEX IF NOT EXISTS idx_family_members_mutual_account
  ON public.family_members(user_id, member_user_id)
  WHERE member_user_id IS NOT NULL;


-- =============================================================================
-- 2. Table: public.family_connection_requests
-- Lifecycle tracking for two-sided, reciprocal Family Care Connections.
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.family_connection_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sender_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  sender_name text NOT NULL CHECK (char_length(trim(sender_name)) > 0),
  sender_nuroved_id text NOT NULL CHECK (char_length(trim(sender_nuroved_id)) >= 8),
  sender_photo_url text,
  recipient_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  recipient_name text NOT NULL CHECK (char_length(trim(recipient_name)) > 0),
  recipient_nuroved_id text NOT NULL CHECK (char_length(trim(recipient_nuroved_id)) >= 8),
  relation text NOT NULL CHECK (char_length(trim(relation)) > 0),
  status text NOT NULL CHECK (status IN ('pending', 'accepted', 'rejected', 'cancelled')) DEFAULT 'pending',
  created_at timestamptz DEFAULT clock_timestamp() NOT NULL,
  updated_at timestamptz DEFAULT clock_timestamp() NOT NULL,
  CONSTRAINT chk_family_requests_non_self CHECK (sender_id <> recipient_id)
);

-- Partial index preventing concurrent or duplicate active pending requests between two users
CREATE UNIQUE INDEX IF NOT EXISTS idx_family_req_unique_pending
  ON public.family_connection_requests (
    LEAST(sender_id, recipient_id),
    GREATEST(sender_id, recipient_id)
  )
  WHERE status = 'pending';

-- Indexing for user inbox queries
CREATE INDEX IF NOT EXISTS idx_family_req_recipient_pending
  ON public.family_connection_requests(recipient_id, status)
  WHERE status = 'pending';

CREATE INDEX IF NOT EXISTS idx_family_req_sender
  ON public.family_connection_requests(sender_id, status);

CREATE INDEX IF NOT EXISTS idx_family_req_recipient_nuroved_id
  ON public.family_connection_requests(recipient_nuroved_id);

-- Automatic updated_at trigger
DROP TRIGGER IF EXISTS trg_family_connection_requests_updated_at ON public.family_connection_requests;
CREATE TRIGGER trg_family_connection_requests_updated_at
BEFORE UPDATE ON public.family_connection_requests
FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();


-- =============================================================================
-- 3. Row Level Security (RLS) on public.family_connection_requests
-- =============================================================================
ALTER TABLE public.family_connection_requests ENABLE ROW LEVEL SECURITY;

-- Select: only sender or recipient can view their requests
DROP POLICY IF EXISTS "requests_select_parties" ON public.family_connection_requests;
CREATE POLICY "requests_select_parties" ON public.family_connection_requests
FOR SELECT USING (
  auth.uid() = sender_id OR
  auth.uid() = recipient_id
);

-- Insert: authenticated user can only insert requests originating from themselves
DROP POLICY IF EXISTS "requests_insert_sender" ON public.family_connection_requests;
CREATE POLICY "requests_insert_sender" ON public.family_connection_requests
FOR INSERT WITH CHECK (
  auth.uid() = sender_id
);

-- Update: recipient can update status to 'accepted' or 'rejected'; sender can update to 'cancelled'
DROP POLICY IF EXISTS "requests_update_parties" ON public.family_connection_requests;
CREATE POLICY "requests_update_parties" ON public.family_connection_requests
FOR UPDATE USING (
  auth.uid() = sender_id OR
  auth.uid() = recipient_id
) WITH CHECK (
  (auth.uid() = recipient_id AND status IN ('accepted', 'rejected')) OR
  (auth.uid() = sender_id AND status = 'cancelled')
);

-- Delete: prevent direct row deletion to preserve connection audit history
DROP POLICY IF EXISTS "requests_delete_prohibited" ON public.family_connection_requests;
CREATE POLICY "requests_delete_prohibited" ON public.family_connection_requests
FOR DELETE USING (false);


-- =============================================================================
-- 4. Atomic PostgreSQL RPC Functions
-- =============================================================================

-- A. Lookup user by public NuroVed ID (privacy safe: returns minimal profile only)
CREATE OR REPLACE FUNCTION public.lookup_user_by_nuroved_id(p_nuroved_id text)
RETURNS TABLE (
  user_id uuid,
  nuroved_id text,
  display_name text,
  photo_url text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_clean text;
BEGIN
  v_clean := UPPER(TRIM(p_nuroved_id));
  IF v_clean = '' THEN
    RETURN;
  END IF;

  RETURN QUERY
  SELECT
    p.id AS user_id,
    ('NV-' || SUBSTRING(UPPER(REPLACE(p.id::text, '-', '')) FROM 1 FOR 4) || '-' ||
     SUBSTRING(UPPER(REPLACE(p.id::text, '-', '')) FROM 5 FOR 4)) AS nuroved_id,
    p.name AS display_name,
    p.photo_url
  FROM public.profiles p
  WHERE
    -- Match by full canonical NuroVed ID format
    ('NV-' || SUBSTRING(UPPER(REPLACE(p.id::text, '-', '')) FROM 1 FOR 4) || '-' ||
     SUBSTRING(UPPER(REPLACE(p.id::text, '-', '')) FROM 5 FOR 4)) = v_clean
    -- Or fallback to match by raw profile UUID
    OR UPPER(REPLACE(p.id::text, '-', '')) LIKE (REPLACE(REPLACE(v_clean, 'NV-', ''), '-', '') || '%')
  LIMIT 1;
END;
$$;


-- B. Send a Family Care Connection Request
CREATE OR REPLACE FUNCTION public.send_family_connection_request(
  p_recipient_nuroved_id text,
  p_relation text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_sender_id uuid;
  v_sender_profile record;
  v_recipient record;
  v_existing_connected boolean;
  v_existing_pending boolean;
  v_new_request record;
BEGIN
  v_sender_id := auth.uid();
  IF v_sender_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '40101';
  END IF;

  -- 1. Load sender profile
  SELECT id, name, photo_url INTO v_sender_profile
  FROM public.profiles
  WHERE id = v_sender_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Sender profile not found' USING ERRCODE = '40401';
  END IF;

  -- 2. Lookup recipient
  SELECT * INTO v_recipient
  FROM public.lookup_user_by_nuroved_id(p_recipient_nuroved_id);

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Recipient user not found with ID: %', p_recipient_nuroved_id USING ERRCODE = '40402';
  END IF;

  -- 3. Self-request guard
  IF v_sender_id = v_recipient.user_id THEN
    RAISE EXCEPTION 'Cannot send connection request to yourself' USING ERRCODE = '40001';
  END IF;

  -- 4. Already connected guard
  SELECT EXISTS(
    SELECT 1 FROM public.family_members
    WHERE user_id = v_sender_id AND member_user_id = v_recipient.user_id
  ) INTO v_existing_connected;

  IF v_existing_connected THEN
    RAISE EXCEPTION 'You are already connected with this user' USING ERRCODE = '40901';
  END IF;

  -- 5. Already pending request guard (either direction)
  SELECT EXISTS(
    SELECT 1 FROM public.family_connection_requests
    WHERE status = 'pending'
      AND ((sender_id = v_sender_id AND recipient_id = v_recipient.user_id) OR
           (sender_id = v_recipient.user_id AND recipient_id = v_sender_id))
  ) INTO v_existing_pending;

  IF v_existing_pending THEN
    RAISE EXCEPTION 'A connection request is already pending with this user' USING ERRCODE = '40902';
  END IF;

  -- 6. Insert pending connection request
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
    ('NV-' || SUBSTRING(UPPER(REPLACE(v_sender_id::text, '-', '')) FROM 1 FOR 4) || '-' ||
     SUBSTRING(UPPER(REPLACE(v_sender_id::text, '-', '')) FROM 5 FOR 4)),
    v_sender_profile.photo_url,
    v_recipient.user_id,
    v_recipient.display_name,
    v_recipient.nuroved_id,
    TRIM(p_relation),
    'pending'
  )
  RETURNING * INTO v_new_request;

  RETURN to_jsonb(v_new_request);
END;
$$;


-- C. Accept Connection Request with Reciprocal Consent
CREATE OR REPLACE FUNCTION public.accept_family_connection_request(
  p_request_id uuid,
  p_reciprocal_relation text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid;
  v_req record;
  v_effective_reciprocal text;
BEGIN
  v_user_id := auth.uid();
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '40101';
  END IF;

  -- Lock target request row for update
  SELECT * INTO v_req
  FROM public.family_connection_requests
  WHERE id = p_request_id AND recipient_id = v_user_id AND status = 'pending'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pending connection request not found or not addressed to you' USING ERRCODE = '40403';
  END IF;

  v_effective_reciprocal := COALESCE(NULLIF(TRIM(p_reciprocal_relation), ''), 'Relative');

  -- 1. Atomically update request to accepted
  UPDATE public.family_connection_requests
  SET status = 'accepted', updated_at = clock_timestamp()
  WHERE id = p_request_id;

  -- 2. Reciprocal insertion: Add Sender into Recipient's family members
  INSERT INTO public.family_members (
    user_id,
    member_user_id,
    name,
    relation,
    nuroved_id,
    photo_url
  )
  VALUES (
    v_req.recipient_id,
    v_req.sender_id,
    v_req.sender_name,
    v_effective_reciprocal,
    v_req.sender_nuroved_id,
    v_req.sender_photo_url
  )
  ON CONFLICT (user_id, member_user_id) DO UPDATE
    SET relation = EXCLUDED.relation,
        name = EXCLUDED.name,
        photo_url = EXCLUDED.photo_url;

  -- 3. Reciprocal insertion: Add Recipient into Sender's family members
  INSERT INTO public.family_members (
    user_id,
    member_user_id,
    name,
    relation,
    nuroved_id
  )
  VALUES (
    v_req.sender_id,
    v_req.recipient_id,
    v_req.recipient_name,
    v_req.relation,
    v_req.recipient_nuroved_id
  )
  ON CONFLICT (user_id, member_user_id) DO UPDATE
    SET relation = EXCLUDED.relation,
        name = EXCLUDED.name;

  -- NOTE: Medical records remain strictly isolated (0 grants created in care_access_grants)
  RETURN true;
END;
$$;


-- D. Reject Connection Request
CREATE OR REPLACE FUNCTION public.reject_family_connection_request(p_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid;
BEGIN
  v_user_id := auth.uid();
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '40101';
  END IF;

  UPDATE public.family_connection_requests
  SET status = 'rejected', updated_at = clock_timestamp()
  WHERE id = p_request_id AND recipient_id = v_user_id AND status = 'pending';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pending connection request not found or not authorized' USING ERRCODE = '40404';
  END IF;

  RETURN true;
END;
$$;


-- E. Cancel Outgoing Connection Request
CREATE OR REPLACE FUNCTION public.cancel_family_connection_request(p_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid;
BEGIN
  v_user_id := auth.uid();
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '40101';
  END IF;

  UPDATE public.family_connection_requests
  SET status = 'cancelled', updated_at = clock_timestamp()
  WHERE id = p_request_id AND sender_id = v_user_id AND status = 'pending';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pending connection request not found or not authorized' USING ERRCODE = '40405';
  END IF;

  RETURN true;
END;
$$;
