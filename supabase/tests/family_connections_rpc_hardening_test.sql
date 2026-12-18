-- =============================================================================
-- Test Suite: supabase/tests/family_connections_rpc_hardening_test.sql
-- Description: Targeted SQL Verification for SEC09-STEP-02D
--              Verifies search_path hardening and explicit EXECUTE privileges
--              on legacy family connection RPC functions:
--                * public.accept_family_connection_request(uuid, text)
--                * public.reject_family_connection_request(uuid)
--                * public.cancel_family_connection_request(uuid)
-- =============================================================================

BEGIN;

-- Setup test roles if missing
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    CREATE ROLE service_role NOLOGIN;
  END IF;
END $$;

-- Seed Test Users
INSERT INTO auth.users (id, email)
VALUES
  ('11111111-1111-1111-1111-111111111111'::uuid, 'alice_rpc@nuroved.com'),
  ('22222222-2222-2222-2222-222222222222'::uuid, 'bob_rpc@nuroved.com'),
  ('33333333-3333-3333-3333-333333333333'::uuid, 'charlie_rpc@nuroved.com'),
  ('44444444-4444-4444-4444-444444444444'::uuid, 'david_rpc@nuroved.com')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.profiles (id, name, email)
VALUES
  ('11111111-1111-1111-1111-111111111111'::uuid, 'Alice RPC', 'alice_rpc@nuroved.com'),
  ('22222222-2222-2222-2222-222222222222'::uuid, 'Bob RPC', 'bob_rpc@nuroved.com'),
  ('33333333-3333-3333-3333-333333333333'::uuid, 'Charlie RPC', 'charlie_rpc@nuroved.com'),
  ('44444444-4444-4444-4444-444444444444'::uuid, 'David RPC', 'david_rpc@nuroved.com')
ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name;


-- =============================================================================
-- TEST 1: Verify SECURITY DEFINER Attribute on All Target RPCs
-- =============================================================================
DO $$
DECLARE
  v_non_secdef_count integer;
BEGIN
  SELECT count(*) INTO v_non_secdef_count
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname IN (
      'accept_family_connection_request',
      'reject_family_connection_request',
      'cancel_family_connection_request'
    )
    AND p.prosecdef = false;

  ASSERT v_non_secdef_count = 0, 'Test 1 Failed: One or more target functions are not SECURITY DEFINER';
  RAISE NOTICE 'Test 1 Passed: All target RPCs are verified as SECURITY DEFINER.';
END;
$$;


-- =============================================================================
-- TEST 2: Verify Hardened search_path (pg_catalog, pg_temp) on All Target RPCs
-- =============================================================================
DO $$
DECLARE
  v_unhardened_count integer;
BEGIN
  SELECT count(*) INTO v_unhardened_count
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname IN (
      'accept_family_connection_request',
      'reject_family_connection_request',
      'cancel_family_connection_request'
    )
    AND (
      p.proconfig IS NULL OR
      NOT (p.proconfig @> ARRAY['search_path=pg_catalog, pg_temp']::text[])
    );

  ASSERT v_unhardened_count = 0, 'Test 2 Failed: Target RPCs do not have hardened search_path = pg_catalog, pg_temp';
  RAISE NOTICE 'Test 2 Passed: All target RPCs declare search_path = pg_catalog, pg_temp.';
END;
$$;


-- =============================================================================
-- TEST 3: Catalog Privilege Verification: anon Denied, authenticated & service_role Granted
-- =============================================================================
DO $$
DECLARE
  v_func record;
  v_can_anon boolean;
  v_can_auth boolean;
  v_can_srv boolean;
BEGIN
  FOR v_func IN
    SELECT p.oid, p.proname, pg_get_function_identity_arguments(p.oid) as args
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'accept_family_connection_request',
        'reject_family_connection_request',
        'cancel_family_connection_request'
      )
  LOOP
    SELECT has_function_privilege('anon', v_func.oid, 'EXECUTE') INTO v_can_anon;
    SELECT has_function_privilege('authenticated', v_func.oid, 'EXECUTE') INTO v_can_auth;
    SELECT has_function_privilege('service_role', v_func.oid, 'EXECUTE') INTO v_can_srv;

    ASSERT v_can_anon = false, 'Test 3 Failed: anon has EXECUTE on ' || v_func.proname;
    ASSERT v_can_auth = true,  'Test 3 Failed: authenticated lacks EXECUTE on ' || v_func.proname;
    ASSERT v_can_srv = true,   'Test 3 Failed: service_role lacks EXECUTE on ' || v_func.proname;
  END LOOP;

  RAISE NOTICE 'Test 3 Passed: Catalog permissions verified (anon=false, authenticated=true, service_role=true).';
END;
$$;


-- =============================================================================
-- TEST 4: Runtime Anonymous Execution Denial (SQLSTATE 42501)
-- =============================================================================
DO $$
DECLARE
  v_denied_cancel boolean := false;
  v_denied_reject boolean := false;
  v_denied_accept boolean := false;
BEGIN
  SET LOCAL role TO anon;
  SET LOCAL "request.jwt.claim.sub" TO '';

  -- Attempt cancel
  BEGIN
    PERFORM public.cancel_family_connection_request('00000000-0000-0000-0000-000000000001'::uuid);
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied_cancel := true;
  END;

  -- Attempt reject
  BEGIN
    PERFORM public.reject_family_connection_request('00000000-0000-0000-0000-000000000001'::uuid);
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied_reject := true;
  END;

  -- Attempt accept
  BEGIN
    PERFORM public.accept_family_connection_request('00000000-0000-0000-0000-000000000001'::uuid, 'Relative');
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied_accept := true;
  END;

  ASSERT v_denied_cancel = true, 'Test 4 Failed: cancel_family_connection_request did not throw 42501 for anon';
  ASSERT v_denied_reject = true, 'Test 4 Failed: reject_family_connection_request did not throw 42501 for anon';
  ASSERT v_denied_accept = true, 'Test 4 Failed: accept_family_connection_request did not throw 42501 for anon';

  RAISE NOTICE 'Test 4 Passed: Anonymous execution at runtime strictly blocked with SQLSTATE 42501 for all target RPCs.';
END;
$$;


-- =============================================================================
-- TEST 5: Authenticated Sender Can Cancel Outgoing Request
-- =============================================================================
DO $$
DECLARE
  v_req_id uuid := 'e0010000-0000-0000-0000-000000000001'::uuid;
  v_res boolean;
  v_status text;
BEGIN
  RESET ROLE;
  INSERT INTO public.family_connection_requests (
    id, sender_id, sender_name, sender_nuroved_id, recipient_id, recipient_name, recipient_nuroved_id, relation, status
  ) VALUES (
    v_req_id,
    '11111111-1111-1111-1111-111111111111'::uuid, 'Alice RPC', 'NV-1111-1111',
    '22222222-2222-2222-2222-222222222222'::uuid, 'Bob RPC', 'NV-2222-2222',
    'Friend', 'pending'
  );

  -- Alice cancels her outgoing request
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  v_res := public.cancel_family_connection_request(v_req_id);
  ASSERT v_res = true, 'Test 5 Failed: cancel_family_connection_request did not return true';

  RESET ROLE;
  SELECT status INTO v_status FROM public.family_connection_requests WHERE id = v_req_id;
  ASSERT v_status = 'cancelled', 'Test 5 Failed: Request status not updated to cancelled';

  RAISE NOTICE 'Test 5 Passed: Authenticated sender successfully cancelled outgoing request.';
END;
$$;


-- =============================================================================
-- TEST 6: Authenticated Recipient Can Reject Incoming Request
-- =============================================================================
DO $$
DECLARE
  v_req_id uuid := 'e0020000-0000-0000-0000-000000000002'::uuid;
  v_res boolean;
  v_status text;
BEGIN
  RESET ROLE;
  INSERT INTO public.family_connection_requests (
    id, sender_id, sender_name, sender_nuroved_id, recipient_id, recipient_name, recipient_nuroved_id, relation, status
  ) VALUES (
    v_req_id,
    '11111111-1111-1111-1111-111111111111'::uuid, 'Alice RPC', 'NV-1111-1111',
    '22222222-2222-2222-2222-222222222222'::uuid, 'Bob RPC', 'NV-2222-2222',
    'Friend', 'pending'
  );

  -- Bob rejects incoming request
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '22222222-2222-2222-2222-222222222222';

  v_res := public.reject_family_connection_request(v_req_id);
  ASSERT v_res = true, 'Test 6 Failed: reject_family_connection_request did not return true';

  RESET ROLE;
  SELECT status INTO v_status FROM public.family_connection_requests WHERE id = v_req_id;
  ASSERT v_status = 'rejected', 'Test 6 Failed: Request status not updated to rejected';

  RAISE NOTICE 'Test 6 Passed: Authenticated recipient successfully rejected incoming request.';
END;
$$;


-- =============================================================================
-- TEST 7: Authenticated Recipient Can Accept Incoming Request (Reciprocal Insert)
-- =============================================================================
DO $$
DECLARE
  v_req_id uuid := 'e0030000-0000-0000-0000-000000000003'::uuid;
  v_res boolean;
  v_status text;
  v_cnt_alice integer;
  v_cnt_charlie integer;
BEGIN
  RESET ROLE;
  INSERT INTO public.family_connection_requests (
    id, sender_id, sender_name, sender_nuroved_id, recipient_id, recipient_name, recipient_nuroved_id, relation, status
  ) VALUES (
    v_req_id,
    '11111111-1111-1111-1111-111111111111'::uuid, 'Alice RPC', 'NV-1111-1111',
    '33333333-3333-3333-3333-333333333333'::uuid, 'Charlie RPC', 'NV-3333-3333',
    'Sister', 'pending'
  );

  -- Charlie accepts incoming request with reciprocal relation 'Brother'
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '33333333-3333-3333-3333-333333333333';

  v_res := public.accept_family_connection_request(v_req_id, 'Brother');
  ASSERT v_res = true, 'Test 7 Failed: accept_family_connection_request did not return true';

  RESET ROLE;
  SELECT status INTO v_status FROM public.family_connection_requests WHERE id = v_req_id;
  ASSERT v_status = 'accepted', 'Test 7 Failed: Request status not updated to accepted';

  -- Verify reciprocal insertions in family_members
  SELECT count(*) INTO v_cnt_charlie
  FROM public.family_members
  WHERE user_id = '33333333-3333-3333-3333-333333333333'::uuid
    AND member_user_id = '11111111-1111-1111-1111-111111111111'::uuid
    AND relation = 'Brother';

  SELECT count(*) INTO v_cnt_alice
  FROM public.family_members
  WHERE user_id = '11111111-1111-1111-1111-111111111111'::uuid
    AND member_user_id = '33333333-3333-3333-3333-333333333333'::uuid
    AND relation = 'Sister';

  ASSERT v_cnt_charlie = 1, 'Test 7 Failed: Reciprocal member row for Charlie missing or incorrect';
  ASSERT v_cnt_alice = 1, 'Test 7 Failed: Member row for Alice missing or incorrect';

  RAISE NOTICE 'Test 7 Passed: Authenticated recipient accepted request with reciprocal family creation.';
END;
$$;


-- =============================================================================
-- TEST 8: Unauthorized Caller Cannot Cancel, Reject, or Accept Another User's Request
-- =============================================================================
DO $$
DECLARE
  v_req_id uuid := 'e0040000-0000-0000-0000-000000000004'::uuid;
  v_denied_cancel boolean := false;
  v_denied_reject boolean := false;
  v_denied_accept boolean := false;
BEGIN
  RESET ROLE;
  INSERT INTO public.family_connection_requests (
    id, sender_id, sender_name, sender_nuroved_id, recipient_id, recipient_name, recipient_nuroved_id, relation, status
  ) VALUES (
    v_req_id,
    '11111111-1111-1111-1111-111111111111'::uuid, 'Alice RPC', 'NV-1111-1111',
    '22222222-2222-2222-2222-222222222222'::uuid, 'Bob RPC', 'NV-2222-2222',
    'Friend', 'pending'
  );

  -- David (stranger) attempts to cancel Alice's request
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '44444444-4444-4444-4444-444444444444';

  BEGIN
    PERFORM public.cancel_family_connection_request(v_req_id);
  EXCEPTION WHEN SQLSTATE '40405' THEN
    v_denied_cancel := true;
  END;

  -- David attempts to reject Alice's request
  BEGIN
    PERFORM public.reject_family_connection_request(v_req_id);
  EXCEPTION WHEN SQLSTATE '40404' THEN
    v_denied_reject := true;
  END;

  -- David attempts to accept Alice's request
  BEGIN
    PERFORM public.accept_family_connection_request(v_req_id, 'Brother');
  EXCEPTION WHEN SQLSTATE '40403' THEN
    v_denied_accept := true;
  END;

  ASSERT v_denied_cancel = true, 'Test 8 Failed: Stranger cancel was not rejected with 40405';
  ASSERT v_denied_reject = true, 'Test 8 Failed: Stranger reject was not rejected with 40404';
  ASSERT v_denied_accept = true, 'Test 8 Failed: Stranger accept was not rejected with 40403';

  RAISE NOTICE 'Test 8 Passed: Unauthorized parties cannot mutate connection requests.';
END;
$$;


-- =============================================================================
-- TEST 9: Terminal Requests Cannot Be Re-transitioned via RPC
-- =============================================================================
DO $$
DECLARE
  v_req_cancel uuid := 'e0050000-0000-0000-0000-000000000005'::uuid;
  v_req_reject uuid := 'e0060000-0000-0000-0000-000000000006'::uuid;
  v_req_accept uuid := 'e0070000-0000-0000-0000-000000000007'::uuid;
  v_denied boolean := false;
BEGIN
  RESET ROLE;
  INSERT INTO public.family_connection_requests (
    id, sender_id, sender_name, sender_nuroved_id, recipient_id, recipient_name, recipient_nuroved_id, relation, status
  ) VALUES
    (v_req_cancel, '11111111-1111-1111-1111-111111111111'::uuid, 'Alice', 'NV-1111-1111', '22222222-2222-2222-2222-222222222222'::uuid, 'Bob', 'NV-2222-2222', 'Friend', 'cancelled'),
    (v_req_reject, '11111111-1111-1111-1111-111111111111'::uuid, 'Alice', 'NV-1111-1111', '22222222-2222-2222-2222-222222222222'::uuid, 'Bob', 'NV-2222-2222', 'Friend', 'rejected'),
    (v_req_accept, '11111111-1111-1111-1111-111111111111'::uuid, 'Alice', 'NV-1111-1111', '22222222-2222-2222-2222-222222222222'::uuid, 'Bob', 'NV-2222-2222', 'Friend', 'accepted');

  -- Alice attempts to cancel already-cancelled request
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';
  BEGIN
    PERFORM public.cancel_family_connection_request(v_req_cancel);
  EXCEPTION WHEN SQLSTATE '40405' THEN
    v_denied := true;
  END;
  ASSERT v_denied = true, 'Test 9 Failed: cancel on cancelled request did not raise 40405';

  -- Bob attempts to reject already-rejected request
  v_denied := false;
  SET LOCAL "request.jwt.claim.sub" TO '22222222-2222-2222-2222-222222222222';
  BEGIN
    PERFORM public.reject_family_connection_request(v_req_reject);
  EXCEPTION WHEN SQLSTATE '40404' THEN
    v_denied := true;
  END;
  ASSERT v_denied = true, 'Test 9 Failed: reject on rejected request did not raise 40404';

  -- Bob attempts to accept already-accepted request
  v_denied := false;
  BEGIN
    PERFORM public.accept_family_connection_request(v_req_accept, 'Brother');
  EXCEPTION WHEN SQLSTATE '40403' THEN
    v_denied := true;
  END;
  ASSERT v_denied = true, 'Test 9 Failed: accept on accepted request did not raise 40403';

  RAISE NOTICE 'Test 9 Passed: Terminal requests cannot be re-transitioned via RPC.';
END;
$$;

ROLLBACK;
