-- =============================================================================
-- Migration: 20261109000002_family_connections_rpc_hardening.sql
-- Description: SEC-09 Step 02D: Harden Legacy Family Connection RPC Permissions & Search Paths
--              - Sets search_path = pg_catalog, pg_temp on legacy SECURITY DEFINER RPCs:
--                * public.accept_family_connection_request(uuid, text)
--                * public.reject_family_connection_request(uuid)
--                * public.cancel_family_connection_request(uuid)
--              - Fully qualifies all application schema objects (public.*, auth.*, pg_catalog.*).
--              - Revokes execution privileges from PUBLIC and anon.
--              - Explicitly grants execution privileges to authenticated and service_role.
--              - Sets ownership to postgres.
-- =============================================================================

-- 1. Hardened cancel_family_connection_request
CREATE OR REPLACE FUNCTION public.cancel_family_connection_request(p_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_user_id uuid;
BEGIN
  v_user_id := auth.uid();
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '40101';
  END IF;

  UPDATE public.family_connection_requests
  SET status = 'cancelled', updated_at = pg_catalog.clock_timestamp()
  WHERE id = p_request_id AND sender_id = v_user_id AND status = 'pending';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pending connection request not found or not authorized' USING ERRCODE = '40405';
  END IF;

  RETURN true;
END;
$$;

ALTER FUNCTION public.cancel_family_connection_request(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.cancel_family_connection_request(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_family_connection_request(uuid) TO authenticated, service_role;


-- 2. Hardened reject_family_connection_request
CREATE OR REPLACE FUNCTION public.reject_family_connection_request(p_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_user_id uuid;
BEGIN
  v_user_id := auth.uid();
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '40101';
  END IF;

  UPDATE public.family_connection_requests
  SET status = 'rejected', updated_at = pg_catalog.clock_timestamp()
  WHERE id = p_request_id AND recipient_id = v_user_id AND status = 'pending';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pending connection request not found or not authorized' USING ERRCODE = '40404';
  END IF;

  RETURN true;
END;
$$;

ALTER FUNCTION public.reject_family_connection_request(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.reject_family_connection_request(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reject_family_connection_request(uuid) TO authenticated, service_role;


-- 3. Hardened accept_family_connection_request
CREATE OR REPLACE FUNCTION public.accept_family_connection_request(
  p_request_id uuid,
  p_reciprocal_relation text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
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

  v_effective_reciprocal := COALESCE(NULLIF(pg_catalog.btrim(p_reciprocal_relation), ''), 'Other');

  -- 1. Atomically update request to accepted
  UPDATE public.family_connection_requests
  SET status = 'accepted', updated_at = pg_catalog.clock_timestamp()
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
    CASE WHEN v_effective_reciprocal IN ('Self', 'Spouse', 'Father', 'Mother', 'Son', 'Daughter', 'Brother', 'Sister', 'Grandparent', 'Other')
         THEN v_effective_reciprocal ELSE 'Other' END,
    v_req.sender_nuroved_id,
    v_req.sender_photo_url
  )
  ON CONFLICT (user_id, member_user_id) WHERE member_user_id IS NOT NULL DO UPDATE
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
    CASE WHEN v_req.relation IN ('Self', 'Spouse', 'Father', 'Mother', 'Son', 'Daughter', 'Brother', 'Sister', 'Grandparent', 'Other')
         THEN v_req.relation ELSE 'Other' END,
    v_req.recipient_nuroved_id
  )
  ON CONFLICT (user_id, member_user_id) WHERE member_user_id IS NOT NULL DO UPDATE
    SET relation = EXCLUDED.relation,
        name = EXCLUDED.name;

  -- NOTE: Medical records remain strictly isolated (0 grants created in care_access_grants)
  RETURN true;
END;
$$;

ALTER FUNCTION public.accept_family_connection_request(uuid, text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.accept_family_connection_request(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.accept_family_connection_request(uuid, text) TO authenticated, service_role;
