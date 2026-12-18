-- =============================================================================
-- Test Suite: supabase/tests/rate_limiting_sec09_test.sql
-- Description: SEC-09 Step 02A Automated SQL Security Verification Suite
-- Validates:
--  1. Outgoing family connection requests within limit (1..10) succeed.
--  2. 11th outgoing family connection request within 1 hour is blocked with SQLSTATE P0004.
--  3. Outgoing user quotas are strictly isolated (User B can send while User A is throttled).
--  4. Cancellation triggers 24-hour pair cooldown for sender to recipient (SQLSTATE P0004).
--  5. Rejection triggers 24-hour pair cooldown for sender to recipient (SQLSTATE P0004).
--  6. A different recipient is NOT affected by the pair cooldown (User A can send to User C).
--  7. Pair cooldown expires after 24 hours (rolling window).
--  8. Transaction rollback atomicity on throttled connection request.
--  9. Direct CRUD on family_connection_request_attempts is denied (SQLSTATE 42501).
--  10. Medical file access authorizations within limit (1..30) succeed and log audit events.
--  11. 31st authorization within 5 minutes is blocked with SQLSTATE P0004.
--  12. Blocked 31st authorization attempt generates zero audit log entries (audit-log defense).
--  13. Medical authorization quotas are isolated per caller (User B is unaffected by User A's limit).
--  14. Unauthorized file access attempts fail with 42501 and do not consume caller or owner quota.
--  15. Invalid record IDs fail with P0002 and do not consume quota.
--  16. Delegated active grant access succeeds and consumes grantee's quota.
--  17. Direct CRUD on medical_file_authorization_attempts is denied (SQLSTATE 42501).
--  18. Administrative retention cleanup functions require service_role.
-- =============================================================================

BEGIN;

-- =============================================================================
-- SETUP: Test Users, Profiles, and Clinical Records
-- =============================================================================
RESET ROLE;

-- Seed Test Users
INSERT INTO auth.users (id, email)
VALUES
  ('11111111-1111-1111-1111-111111111111'::uuid, 'alice_sec09@nuroved.com'),
  ('22222222-2222-2222-2222-222222222222'::uuid, 'bob_sec09@nuroved.com'),
  ('33333333-3333-3333-3333-333333333333'::uuid, 'charlie_sec09@nuroved.com'),
  ('44444444-4444-4444-4444-444444444444'::uuid, 'dr_dave_sec09@nuroved.com'),
  ('b0010000-0000-0000-0000-000000000001'::uuid, 'target_01@nuroved.com'),
  ('b0020000-0000-0000-0000-000000000002'::uuid, 'target_02@nuroved.com'),
  ('b0030000-0000-0000-0000-000000000003'::uuid, 'target_03@nuroved.com'),
  ('b0040000-0000-0000-0000-000000000004'::uuid, 'target_04@nuroved.com'),
  ('b0050000-0000-0000-0000-000000000005'::uuid, 'target_05@nuroved.com'),
  ('b0060000-0000-0000-0000-000000000006'::uuid, 'target_06@nuroved.com'),
  ('b0070000-0000-0000-0000-000000000007'::uuid, 'target_07@nuroved.com'),
  ('b0080000-0000-0000-0000-000000000008'::uuid, 'target_08@nuroved.com'),
  ('b0090000-0000-0000-0000-000000000009'::uuid, 'target_09@nuroved.com'),
  ('b0100000-0000-0000-0000-000000000010'::uuid, 'target_10@nuroved.com'),
  ('b0110000-0000-0000-0000-000000000011'::uuid, 'target_11@nuroved.com'),
  ('b0120000-0000-0000-0000-000000000012'::uuid, 'target_12@nuroved.com')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.profiles (id, name, email, phone, date_of_birth)
VALUES
  ('11111111-1111-1111-1111-111111111111'::uuid, 'Alice Sec09', 'alice_sec09@nuroved.com', '+919999000001', '1990-01-01'),
  ('22222222-2222-2222-2222-222222222222'::uuid, 'Bob Sec09', 'bob_sec09@nuroved.com', '+919999000002', '1985-05-15'),
  ('33333333-3333-3333-3333-333333333333'::uuid, 'Charlie Sec09', 'charlie_sec09@nuroved.com', '+919999000003', '1992-08-20'),
  ('44444444-4444-4444-4444-444444444444'::uuid, 'Dr Dave Sec09', 'dr_dave_sec09@nuroved.com', '+919999000004', '1980-03-10'),
  ('b0010000-0000-0000-0000-000000000001'::uuid, 'Target 01', 'target_01@nuroved.com', '+919999000005', '1991-01-01'),
  ('b0020000-0000-0000-0000-000000000002'::uuid, 'Target 02', 'target_02@nuroved.com', '+919999000006', '1991-01-02'),
  ('b0030000-0000-0000-0000-000000000003'::uuid, 'Target 03', 'target_03@nuroved.com', '+919999000007', '1991-01-03'),
  ('b0040000-0000-0000-0000-000000000004'::uuid, 'Target 04', 'target_04@nuroved.com', '+919999000008', '1991-01-04'),
  ('b0050000-0000-0000-0000-000000000005'::uuid, 'Target 05', 'target_05@nuroved.com', '+919999000009', '1991-01-05'),
  ('b0060000-0000-0000-0000-000000000006'::uuid, 'Target 06', 'target_06@nuroved.com', '+919999000010', '1991-01-06'),
  ('b0070000-0000-0000-0000-000000000007'::uuid, 'Target 07', 'target_07@nuroved.com', '+919999000011', '1991-01-07'),
  ('b0080000-0000-0000-0000-000000000008'::uuid, 'Target 08', 'target_08@nuroved.com', '+919999000012', '1991-01-08'),
  ('b0090000-0000-0000-0000-000000000009'::uuid, 'Target 09', 'target_09@nuroved.com', '+919999000013', '1991-01-09'),
  ('b0100000-0000-0000-0000-000000000010'::uuid, 'Target 10', 'target_10@nuroved.com', '+919999000014', '1991-01-10'),
  ('b0110000-0000-0000-0000-000000000011'::uuid, 'Target 11', 'target_11@nuroved.com', '+919999000015', '1991-01-11'),
  ('b0120000-0000-0000-0000-000000000012'::uuid, 'Target 12', 'target_12@nuroved.com', '+919999000016', '1991-01-12')
ON CONFLICT (id) DO UPDATE
SET name = EXCLUDED.name;

-- Seed Medical Record for Alice
INSERT INTO public.medical_records (
  id,
  user_id,
  title,
  record_type,
  record_date,
  storage_path,
  file_name
)
VALUES (
  '11111111-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid,
  '11111111-1111-1111-1111-111111111111'::uuid,
  'Alice Baseline Blood Glucose',
  'Lab Report',
  '2026-11-01'::date,
  '11111111-1111-1111-1111-111111111111/11111111-1111-1111-1111-111111111111/11111111-aaaa-aaaa-aaaa-aaaaaaaaaaaa/glucose.pdf',
  'glucose.pdf'
)
ON CONFLICT (id) DO NOTHING;

-- Seed Medical Record for Bob
INSERT INTO public.medical_records (
  id,
  user_id,
  title,
  record_type,
  record_date,
  storage_path,
  file_name
)
VALUES (
  '22222222-bbbb-bbbb-bbbb-bbbbbbbbbbbb'::uuid,
  '22222222-2222-2222-2222-222222222222'::uuid,
  'Bob Confidential ECG',
  'Imaging/X-Ray',
  '2026-11-02'::date,
  '22222222-2222-2222-2222-222222222222/22222222-2222-2222-2222-222222222222/22222222-bbbb-bbbb-bbbb-bbbbbbbbbbbb/ecg.pdf',
  'ecg.pdf'
)
ON CONFLICT (id) DO NOTHING;

-- Grant Dave delegated read access to Alice's medical records
INSERT INTO public.care_access_grants (
  id,
  patient_id,
  grantee_id,
  grantee_email,
  grantee_name,
  access_type,
  scopes,
  purpose,
  status,
  expires_at
)
VALUES (
  '44444444-dddd-dddd-dddd-dddddddddddd'::uuid,
  '11111111-1111-1111-1111-111111111111'::uuid,
  '44444444-4444-4444-4444-444444444444'::uuid,
  'dr_dave_sec09@nuroved.com',
  'Dr Dave Sec09',
  'view_only',
  ARRAY['medical_records']::text[],
  'Consultation',
  'active',
  clock_timestamp() + interval '30 days'
)
ON CONFLICT (id) DO NOTHING;


-- =============================================================================
-- TEST 1: Outgoing Family Connection Requests Within Limit (1..10) Succeed
-- =============================================================================
DO $$
DECLARE
  v_res jsonb;
  v_i integer;
  v_nuroved_id text;
BEGIN
  RESET ROLE;
  DELETE FROM public.family_connection_request_attempts WHERE user_id = '11111111-1111-1111-1111-111111111111'::uuid;

  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  -- Send requests 1..10 to targets 1..10
  FOR v_i IN 1..10 LOOP
    v_nuroved_id := 'NV-B0' || pg_catalog.to_char(v_i, 'FM00') || '-0000';
    v_res := public.send_family_connection_request(v_nuroved_id, 'Friend');
    ASSERT v_res->>'status' = 'pending', 'Test 1 Failed: Request ' || v_i || ' did not return pending status';
  END LOOP;

  RAISE NOTICE 'Test 1 Passed: Outgoing family connection requests within limit (1..10) all succeeded.';
END;
$$;


-- =============================================================================
-- TEST 2: 11th Request Within 1 Hour Blocked With SQLSTATE P0004
-- =============================================================================
DO $$
DECLARE
  v_blocked boolean := false;
  v_sqlstate text;
  v_msg text;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  BEGIN
    PERFORM public.send_family_connection_request('NV-B011-0000', 'Friend');
  EXCEPTION
    WHEN SQLSTATE 'P0004' THEN
      v_blocked := true;
  END;

  ASSERT v_blocked = true, 'Test 2 Failed: 11th connection request was not blocked with P0004';
  RAISE NOTICE 'Test 2 Passed: 11th outgoing connection request strictly blocked with SQLSTATE P0004.';
END;
$$;


-- =============================================================================
-- TEST 3: Outgoing User Quotas Are Strictly Isolated
-- =============================================================================
DO $$
DECLARE
  v_res jsonb;
BEGIN
  -- Bob sends request while Alice is at 10/10 limit
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '22222222-2222-2222-2222-222222222222';

  v_res := public.send_family_connection_request('NV-B011-0000', 'Colleague');
  ASSERT v_res->>'status' = 'pending', 'Test 3 Failed: Bob was incorrectly blocked by Alice quota';

  RAISE NOTICE 'Test 3 Passed: Connection request quotas are strictly isolated per sender identity.';
END;
$$;


-- =============================================================================
-- TEST 4: Pair Cooldown After Cancellation (SQLSTATE P0004)
-- =============================================================================
DO $$
DECLARE
  v_req jsonb;
  v_req_id uuid;
  v_blocked boolean := false;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '33333333-3333-3333-3333-333333333333'; -- Charlie

  -- Charlie sends request to Target 12
  v_req := public.send_family_connection_request('NV-B012-0000', 'Cousin');
  v_req_id := (v_req->>'id')::uuid;

  -- Charlie cancels the request
  PERFORM public.cancel_family_connection_request(v_req_id);

  -- Charlie immediately attempts to resend to Target 12
  BEGIN
    PERFORM public.send_family_connection_request('NV-B012-0000', 'Cousin');
  EXCEPTION
    WHEN SQLSTATE 'P0004' THEN
      v_blocked := true;
  END;

  ASSERT v_blocked = true, 'Test 4 Failed: Re-sending to cancelled recipient was not blocked with P0004';
  RAISE NOTICE 'Test 4 Passed: 24-hour pair cooldown enforced after request cancellation.';
END;
$$;


-- =============================================================================
-- TEST 5: Pair Cooldown After Rejection (SQLSTATE P0004)
-- =============================================================================
DO $$
DECLARE
  v_req jsonb;
  v_req_id uuid;
  v_blocked boolean := false;
BEGIN
  -- Charlie sends request to Bob
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '33333333-3333-3333-3333-333333333333';
  v_req := public.send_family_connection_request('NV-2222-2222', 'Brother');
  v_req_id := (v_req->>'id')::uuid;

  -- Bob rejects the request
  SET LOCAL "request.jwt.claim.sub" TO '22222222-2222-2222-2222-222222222222';
  PERFORM public.reject_family_connection_request(v_req_id);

  -- Charlie immediately attempts to send another request to Bob
  SET LOCAL "request.jwt.claim.sub" TO '33333333-3333-3333-3333-333333333333';
  BEGIN
    PERFORM public.send_family_connection_request('NV-2222-2222', 'Brother');
  EXCEPTION
    WHEN SQLSTATE 'P0004' THEN
      v_blocked := true;
  END;

  ASSERT v_blocked = true, 'Test 5 Failed: Re-sending to rejecting recipient was not blocked with P0004';
  RAISE NOTICE 'Test 5 Passed: 24-hour pair cooldown enforced after request rejection.';
END;
$$;


-- =============================================================================
-- TEST 6: Different Recipient Not Incorrectly Sharing Pair Cooldown
-- =============================================================================
DO $$
DECLARE
  v_res jsonb;
BEGIN
  -- Charlie is in pair cooldown with Target 12 and Bob, but sends to Target 09
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '33333333-3333-3333-3333-333333333333';

  v_res := public.send_family_connection_request('NV-B009-0000', 'Sister');
  ASSERT v_res->>'status' = 'pending', 'Test 6 Failed: Charlie was blocked from sending to unrelated recipient';

  RAISE NOTICE 'Test 6 Passed: Pair cooldown is strictly scoped to the specific (sender, recipient) pair.';
END;
$$;


-- =============================================================================
-- TEST 7: Pair Cooldown Rolling-Window Expiration (After 24 Hours)
-- =============================================================================
DO $$
DECLARE
  v_res jsonb;
BEGIN
  -- Simulate passage of 25 hours on Charlie's cancelled request to Target 12
  RESET ROLE;
  ALTER TABLE public.family_connection_requests DISABLE TRIGGER trg_family_connection_requests_updated_at;
  UPDATE public.family_connection_requests
  SET updated_at = pg_catalog.clock_timestamp() - interval '25 hours'
  WHERE sender_id = '33333333-3333-3333-3333-333333333333'::uuid
    AND recipient_id = 'b0120000-0000-0000-0000-000000000012'::uuid;
  ALTER TABLE public.family_connection_requests ENABLE TRIGGER trg_family_connection_requests_updated_at;

  -- Charlie retries sending to Target 12
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '33333333-3333-3333-3333-333333333333';

  v_res := public.send_family_connection_request('NV-B012-0000', 'Cousin');
  ASSERT v_res->>'status' = 'pending', 'Test 7 Failed: Request blocked after 24h cooldown expired';

  RAISE NOTICE 'Test 7 Passed: Pair cooldown cleanly expires after 24 hours.';
END;
$$;


-- =============================================================================
-- TEST 8: Transaction Rollback Atomicity on Throttled Connection Request
-- =============================================================================
DO $$
DECLARE
  v_count_before integer;
  v_count_after integer;
BEGIN
  RESET ROLE;
  SELECT pg_catalog.count(*) INTO v_count_before
  FROM public.family_connection_request_attempts
  WHERE user_id = '11111111-1111-1111-1111-111111111111'::uuid;

  -- Alice is at 10/10 and fails with P0004
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  BEGIN
    PERFORM public.send_family_connection_request('NV-B011-0000', 'Friend');
  EXCEPTION
    WHEN SQLSTATE 'P0004' THEN
      NULL;
  END;

  RESET ROLE;
  SELECT pg_catalog.count(*) INTO v_count_after
  FROM public.family_connection_request_attempts
  WHERE user_id = '11111111-1111-1111-1111-111111111111'::uuid;

  ASSERT v_count_before = v_count_after, 'Test 8 Failed: Failed request leaked row into tracking table';
  RAISE NOTICE 'Test 8 Passed: Rollback atomicity confirmed; no partial state on rate limit failure.';
END;
$$;


-- =============================================================================
-- TEST 9: Direct CRUD on family_connection_request_attempts is Denied (42501)
-- =============================================================================
DO $$
DECLARE
  v_denied boolean := false;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  BEGIN
    EXECUTE 'SELECT count(*) FROM public.family_connection_request_attempts';
  EXCEPTION
    WHEN SQLSTATE '42501' OR insufficient_privilege THEN
      v_denied := true;
  END;

  ASSERT v_denied = true, 'Test 9 Failed: Authenticated role could query tracking table';
  RAISE NOTICE 'Test 9 Passed: Direct CRUD on family_connection_request_attempts strictly denied.';
END;
$$;


-- =============================================================================
-- TEST 10: Medical File Authorizations Within Limit (1..30)
-- =============================================================================
DO $$
DECLARE
  v_path text;
  v_i integer;
  v_audit_count integer;
BEGIN
  RESET ROLE;
  DELETE FROM public.medical_file_authorization_attempts WHERE user_id = '11111111-1111-1111-1111-111111111111'::uuid;

  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111'; -- Alice

  -- Authorize access 30 times
  FOR v_i IN 1..30 LOOP
    v_path := public.authorize_medical_file_access('11111111-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid);
    ASSERT v_path LIKE '%glucose.pdf', 'Test 10 Failed: Path mismatch on iteration ' || v_i;
  END LOOP;

  -- Verify 30 audit events were generated
  RESET ROLE;
  SELECT pg_catalog.count(*) INTO v_audit_count
  FROM public.audit_events
  WHERE user_id = '11111111-1111-1111-1111-111111111111'::uuid
    AND event_type = 'record_read';

  ASSERT v_audit_count >= 30, 'Test 10 Failed: Expected at least 30 audit events, got ' || v_audit_count;
  RAISE NOTICE 'Test 10 Passed: 30 medical file authorizations succeeded with corresponding audit events.';
END;
$$;


-- =============================================================================
-- TEST 11: 31st Medical File Authorization Blocked With SQLSTATE P0004
-- =============================================================================
DO $$
DECLARE
  v_blocked boolean := false;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  BEGIN
    PERFORM public.authorize_medical_file_access('11111111-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid);
  EXCEPTION
    WHEN SQLSTATE 'P0004' THEN
      v_blocked := true;
  END;

  ASSERT v_blocked = true, 'Test 11 Failed: 31st authorization was not blocked with P0004';
  RAISE NOTICE 'Test 11 Passed: 31st medical file authorization strictly blocked with SQLSTATE P0004.';
END;
$$;


-- =============================================================================
-- TEST 12: Blocked 31st Authorization Generates Zero Audit Log Entries
-- =============================================================================
DO $$
DECLARE
  v_count_before integer;
  v_count_after integer;
BEGIN
  RESET ROLE;
  SELECT pg_catalog.count(*) INTO v_count_before
  FROM public.audit_events
  WHERE user_id = '11111111-1111-1111-1111-111111111111'::uuid;

  -- 31st attempt fails with P0004
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  BEGIN
    PERFORM public.authorize_medical_file_access('11111111-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid);
  EXCEPTION
    WHEN SQLSTATE 'P0004' THEN
      NULL;
  END;

  RESET ROLE;
  SELECT pg_catalog.count(*) INTO v_count_after
  FROM public.audit_events
  WHERE user_id = '11111111-1111-1111-1111-111111111111'::uuid;

  ASSERT v_count_before = v_count_after, 'Test 12 Failed: Blocked authorization leaked an audit event (before=' || v_count_before || ', after=' || v_count_after || ')';
  RAISE NOTICE 'Test 12 Passed: Blocked authorization attempt generated zero audit events (audit log protected).';
END;
$$;


-- =============================================================================
-- TEST 13: Medical Authorization Quotas Are Isolated Per Caller
-- =============================================================================
DO $$
DECLARE
  v_path text;
BEGIN
  -- Bob accesses his record while Alice is throttled at 30/30
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '22222222-2222-2222-2222-222222222222';

  v_path := public.authorize_medical_file_access('22222222-bbbb-bbbb-bbbb-bbbbbbbbbbbb'::uuid);
  ASSERT v_path LIKE '%ecg.pdf', 'Test 13 Failed: Bob authorization failed';

  RAISE NOTICE 'Test 13 Passed: Medical file authorization quotas are strictly isolated per caller.';
END;
$$;


-- =============================================================================
-- TEST 14: Unauthorized Access Attempts Fail With 42501 & Do Not Consume Quota
-- =============================================================================
DO $$
DECLARE
  v_denied boolean := false;
  v_charlie_quota_before integer;
  v_charlie_quota_after integer;
  v_bob_quota_before integer;
  v_bob_quota_after integer;
BEGIN
  RESET ROLE;
  SELECT pg_catalog.count(*) INTO v_charlie_quota_before
  FROM public.medical_file_authorization_attempts
  WHERE user_id = '33333333-3333-3333-3333-333333333333'::uuid;

  SELECT pg_catalog.count(*) INTO v_bob_quota_before
  FROM public.medical_file_authorization_attempts
  WHERE user_id = '22222222-2222-2222-2222-222222222222'::uuid;

  -- Charlie attempts to access Bob's private record without grant
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '33333333-3333-3333-3333-333333333333';

  BEGIN
    PERFORM public.authorize_medical_file_access('22222222-bbbb-bbbb-bbbb-bbbbbbbbbbbb'::uuid);
  EXCEPTION
    WHEN SQLSTATE '42501' OR insufficient_privilege THEN
      v_denied := true;
  END;

  ASSERT v_denied = true, 'Test 14 Failed: Unauthorized access did not raise 42501';

  RESET ROLE;
  SELECT pg_catalog.count(*) INTO v_charlie_quota_after
  FROM public.medical_file_authorization_attempts
  WHERE user_id = '33333333-3333-3333-3333-333333333333'::uuid;

  SELECT pg_catalog.count(*) INTO v_bob_quota_after
  FROM public.medical_file_authorization_attempts
  WHERE user_id = '22222222-2222-2222-2222-222222222222'::uuid;

  ASSERT v_charlie_quota_before = v_charlie_quota_after, 'Test 14 Failed: Charlie quota consumed by unauthorized attempt';
  ASSERT v_bob_quota_before = v_bob_quota_after, 'Test 14 Failed: Bob quota consumed by attacker probe attempt';

  RAISE NOTICE 'Test 14 Passed: Unauthorized access denied with 42501 and consumes zero authorization quota.';
END;
$$;


-- =============================================================================
-- TEST 15: Invalid Record IDs Fail With P0002 & Do Not Consume Quota
-- =============================================================================
DO $$
DECLARE
  v_not_found boolean := false;
  v_quota_before integer;
  v_quota_after integer;
BEGIN
  RESET ROLE;
  SELECT pg_catalog.count(*) INTO v_quota_before
  FROM public.medical_file_authorization_attempts
  WHERE user_id = '33333333-3333-3333-3333-333333333333'::uuid;

  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '33333333-3333-3333-3333-333333333333';

  BEGIN
    PERFORM public.authorize_medical_file_access('99999999-9999-9999-9999-999999999999'::uuid);
  EXCEPTION
    WHEN SQLSTATE 'P0002' OR no_data_found THEN
      v_not_found := true;
  END;

  ASSERT v_not_found = true, 'Test 15 Failed: Non-existent record did not raise P0002';

  RESET ROLE;
  SELECT pg_catalog.count(*) INTO v_quota_after
  FROM public.medical_file_authorization_attempts
  WHERE user_id = '33333333-3333-3333-3333-333333333333'::uuid;

  ASSERT v_quota_before = v_quota_after, 'Test 15 Failed: Quota consumed by invalid record lookup';
  RAISE NOTICE 'Test 15 Passed: Invalid record lookup fails closed with P0002 and consumes zero quota.';
END;
$$;


-- =============================================================================
-- TEST 16: Delegated Active Grant Access Succeeds & Consumes Grantee Quota
-- =============================================================================
DO $$
DECLARE
  v_path text;
  v_dave_quota integer;
  v_alice_quota integer;
BEGIN
  -- Dr. Dave accesses Alice's record using delegated grant
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '44444444-4444-4444-4444-444444444444';

  v_path := public.authorize_medical_file_access('11111111-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid);
  ASSERT v_path LIKE '%glucose.pdf', 'Test 16 Failed: Delegated access returned wrong path';

  RESET ROLE;
  SELECT pg_catalog.count(*) INTO v_dave_quota
  FROM public.medical_file_authorization_attempts
  WHERE user_id = '44444444-4444-4444-4444-444444444444'::uuid;

  ASSERT v_dave_quota = 1, 'Test 16 Failed: Dave quota was not incremented (expected 1, got ' || v_dave_quota || ')';
  RAISE NOTICE 'Test 16 Passed: Delegated clinician grant access succeeds and consumes grantee quota.';
END;
$$;


-- =============================================================================
-- TEST 17: Direct CRUD on medical_file_authorization_attempts is Denied (42501)
-- =============================================================================
DO $$
DECLARE
  v_denied boolean := false;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  BEGIN
    EXECUTE 'SELECT count(*) FROM public.medical_file_authorization_attempts';
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied := true;
  END;

  ASSERT v_denied = true, 'Test 17 Failed: Authenticated role could query medical authorization tracking table';
  RAISE NOTICE 'Test 17 Passed: Direct CRUD on medical_file_authorization_attempts strictly denied.';
END;
$$;


-- =============================================================================
-- TEST 18: Administrative Retention Cleanup Functions Require service_role
-- =============================================================================
DO $$
DECLARE
  v_denied_family boolean := false;
  v_denied_med boolean := false;
  v_cleaned integer;
BEGIN
  -- Denied to authenticated
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  BEGIN
    PERFORM public.cleanup_expired_family_request_attempts();
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied_family := true;
  END;

  BEGIN
    PERFORM public.cleanup_expired_medical_file_authorization_attempts();
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied_med := true;
  END;

  ASSERT v_denied_family = true, 'Test 18 Failed: cleanup_expired_family_request_attempts permitted to authenticated';
  ASSERT v_denied_med = true, 'Test 18 Failed: cleanup_expired_medical_file_authorization_attempts permitted to authenticated';

  -- Authorized for service_role
  RESET ROLE;
  SET LOCAL role TO service_role;
  v_cleaned := public.cleanup_expired_family_request_attempts();
  v_cleaned := public.cleanup_expired_medical_file_authorization_attempts();

  RAISE NOTICE 'Test 18 Passed: Retention cleanup functions strictly restricted to service_role.';
END;
$$;


-- =============================================================================
-- TEST 19: SEC09-STEP-02C: Sender Can Cancel Pending Request, But Cannot Mutate Cancelled Row
-- =============================================================================
DO $$
DECLARE
  v_cnt integer;
  v_ts_before timestamptz;
  v_ts_after timestamptz;
BEGIN
  RESET ROLE;
  INSERT INTO public.family_connection_requests (
    id, sender_id, sender_name, sender_nuroved_id, recipient_id, recipient_name, recipient_nuroved_id, relation, status
  ) VALUES (
    'c0010000-0000-0000-0000-000000000001'::uuid,
    '11111111-1111-1111-1111-111111111111'::uuid, 'Alice Sec09', 'NV-1111-1111',
    '22222222-2222-2222-2222-222222222222'::uuid, 'Bob Sec09', 'NV-2222-2222',
    'Friend', 'pending'
  );

  -- Alice (sender) cancels her pending request
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  UPDATE public.family_connection_requests
  SET status = 'cancelled'
  WHERE id = 'c0010000-0000-0000-0000-000000000001'::uuid;
  GET DIAGNOSTICS v_cnt = ROW_COUNT;
  ASSERT v_cnt = 1, 'Test 19 Failed: Sender could not cancel pending request';

  SELECT updated_at INTO v_ts_before FROM public.family_connection_requests WHERE id = 'c0010000-0000-0000-0000-000000000001'::uuid;
  PERFORM pg_catalog.pg_sleep(0.02);

  -- Alice attempts to mutate the already-cancelled request
  UPDATE public.family_connection_requests
  SET status = 'cancelled'
  WHERE id = 'c0010000-0000-0000-0000-000000000001'::uuid;
  GET DIAGNOSTICS v_cnt = ROW_COUNT;
  ASSERT v_cnt = 0, 'Test 19 Failed: Sender modified an already-cancelled request (expected 0 rows updated, got ' || v_cnt || ')';

  SELECT updated_at INTO v_ts_after FROM public.family_connection_requests WHERE id = 'c0010000-0000-0000-0000-000000000001'::uuid;
  ASSERT v_ts_before = v_ts_after, 'Test 19 Failed: updated_at advanced on cancelled row';

  RAISE NOTICE 'Test 19 Passed: Sender can cancel pending request; already-cancelled row is strictly immutable.';
END;
$$;


-- =============================================================================
-- TEST 20: SEC09-STEP-02C: Recipient Can Reject Pending Request, But Cannot Mutate Rejected Row
-- =============================================================================
DO $$
DECLARE
  v_cnt integer;
  v_ts_before timestamptz;
  v_ts_after timestamptz;
BEGIN
  RESET ROLE;
  INSERT INTO public.family_connection_requests (
    id, sender_id, sender_name, sender_nuroved_id, recipient_id, recipient_name, recipient_nuroved_id, relation, status
  ) VALUES (
    'c0020000-0000-0000-0000-000000000002'::uuid,
    '11111111-1111-1111-1111-111111111111'::uuid, 'Alice Sec09', 'NV-1111-1111',
    '22222222-2222-2222-2222-222222222222'::uuid, 'Bob Sec09', 'NV-2222-2222',
    'Cousin', 'pending'
  );

  -- Bob (recipient) rejects pending request
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '22222222-2222-2222-2222-222222222222';

  UPDATE public.family_connection_requests
  SET status = 'rejected'
  WHERE id = 'c0020000-0000-0000-0000-000000000002'::uuid;
  GET DIAGNOSTICS v_cnt = ROW_COUNT;
  ASSERT v_cnt = 1, 'Test 20 Failed: Recipient could not reject pending request';

  SELECT updated_at INTO v_ts_before FROM public.family_connection_requests WHERE id = 'c0020000-0000-0000-0000-000000000002'::uuid;
  PERFORM pg_catalog.pg_sleep(0.02);

  -- Bob attempts to update the already-rejected request
  UPDATE public.family_connection_requests
  SET status = 'rejected'
  WHERE id = 'c0020000-0000-0000-0000-000000000002'::uuid;
  GET DIAGNOSTICS v_cnt = ROW_COUNT;
  ASSERT v_cnt = 0, 'Test 20 Failed: Recipient modified an already-rejected request (expected 0 rows updated, got ' || v_cnt || ')';

  -- Alice (sender) also cannot modify the rejected request
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';
  UPDATE public.family_connection_requests
  SET status = 'cancelled'
  WHERE id = 'c0020000-0000-0000-0000-000000000002'::uuid;
  GET DIAGNOSTICS v_cnt = ROW_COUNT;
  ASSERT v_cnt = 0, 'Test 20 Failed: Sender modified an already-rejected request';

  SELECT updated_at INTO v_ts_after FROM public.family_connection_requests WHERE id = 'c0020000-0000-0000-0000-000000000002'::uuid;
  ASSERT v_ts_before = v_ts_after, 'Test 20 Failed: updated_at advanced on rejected row';

  RAISE NOTICE 'Test 20 Passed: Recipient can reject pending request; already-rejected row is strictly immutable.';
END;
$$;


-- =============================================================================
-- TEST 21: SEC09-STEP-02C: Recipient Can Accept Pending Request; Accepted Row Immutable
-- =============================================================================
DO $$
DECLARE
  v_cnt integer;
  v_ts_before timestamptz;
  v_ts_after timestamptz;
BEGIN
  RESET ROLE;
  INSERT INTO public.family_connection_requests (
    id, sender_id, sender_name, sender_nuroved_id, recipient_id, recipient_name, recipient_nuroved_id, relation, status
  ) VALUES (
    'c0030000-0000-0000-0000-000000000003'::uuid,
    '11111111-1111-1111-1111-111111111111'::uuid, 'Alice Sec09', 'NV-1111-1111',
    '33333333-3333-3333-3333-333333333333'::uuid, 'Charlie Sec09', 'NV-3333-3333',
    'Friend', 'pending'
  );

  -- Charlie (recipient) accepts pending request
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '33333333-3333-3333-3333-333333333333';

  UPDATE public.family_connection_requests
  SET status = 'accepted'
  WHERE id = 'c0030000-0000-0000-0000-000000000003'::uuid;
  GET DIAGNOSTICS v_cnt = ROW_COUNT;
  ASSERT v_cnt = 1, 'Test 21 Failed: Recipient could not accept pending request';

  SELECT updated_at INTO v_ts_before FROM public.family_connection_requests WHERE id = 'c0030000-0000-0000-0000-000000000003'::uuid;
  PERFORM pg_catalog.pg_sleep(0.02);

  -- Neither party can update the accepted request through the update path
  UPDATE public.family_connection_requests
  SET status = 'rejected'
  WHERE id = 'c0030000-0000-0000-0000-000000000003'::uuid;
  GET DIAGNOSTICS v_cnt = ROW_COUNT;
  ASSERT v_cnt = 0, 'Test 21 Failed: Recipient modified an accepted request';

  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';
  UPDATE public.family_connection_requests
  SET status = 'cancelled'
  WHERE id = 'c0030000-0000-0000-0000-000000000003'::uuid;
  GET DIAGNOSTICS v_cnt = ROW_COUNT;
  ASSERT v_cnt = 0, 'Test 21 Failed: Sender modified an accepted request';

  SELECT updated_at INTO v_ts_after FROM public.family_connection_requests WHERE id = 'c0030000-0000-0000-0000-000000000003'::uuid;
  ASSERT v_ts_before = v_ts_after, 'Test 21 Failed: updated_at advanced on accepted row';

  RAISE NOTICE 'Test 21 Passed: Recipient can accept pending request; accepted row is strictly immutable.';
END;
$$;


-- =============================================================================
-- TEST 22: SEC09-STEP-02C: User Cannot Modify Protected Non-Status Columns
-- =============================================================================
DO $$
DECLARE
  v_denied_recipient boolean := false;
  v_denied_sender boolean := false;
  v_denied_relation boolean := false;
BEGIN
  RESET ROLE;
  INSERT INTO public.family_connection_requests (
    id, sender_id, sender_name, sender_nuroved_id, recipient_id, recipient_name, recipient_nuroved_id, relation, status
  ) VALUES (
    'c0040000-0000-0000-0000-000000000004'::uuid,
    '11111111-1111-1111-1111-111111111111'::uuid, 'Alice Sec09', 'NV-1111-1111',
    '33333333-3333-3333-3333-333333333333'::uuid, 'Charlie Sec09', 'NV-3333-3333',
    'Friend', 'pending'
  );

  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

  -- Attempt to mutate recipient_id
  BEGIN
    UPDATE public.family_connection_requests
    SET recipient_id = '22222222-2222-2222-2222-222222222222'::uuid
    WHERE id = 'c0040000-0000-0000-0000-000000000004'::uuid;
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied_recipient := true;
  END;

  -- Attempt to mutate sender_id
  BEGIN
    UPDATE public.family_connection_requests
    SET sender_id = '22222222-2222-2222-2222-222222222222'::uuid
    WHERE id = 'c0040000-0000-0000-0000-000000000004'::uuid;
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied_sender := true;
  END;

  -- Attempt to mutate relation
  BEGIN
    UPDATE public.family_connection_requests
    SET relation = 'Other'
    WHERE id = 'c0040000-0000-0000-0000-000000000004'::uuid;
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied_relation := true;
  END;

  ASSERT v_denied_recipient = true, 'Test 22 Failed: Modifying recipient_id was permitted';
  ASSERT v_denied_sender = true, 'Test 22 Failed: Modifying sender_id was permitted';
  ASSERT v_denied_relation = true, 'Test 22 Failed: Modifying relation was permitted';

  RAISE NOTICE 'Test 22 Passed: Authenticated clients cannot modify protected columns (column privileges enforced).';
END;
$$;


-- =============================================================================
-- TEST 23: SEC09-STEP-02C: Reciprocal Request Remains Blocked During 24-Hour Cooldown
-- =============================================================================
DO $$
DECLARE
  v_req jsonb;
  v_req_id uuid;
  v_blocked boolean := false;
BEGIN
  RESET ROLE;
  -- Target 05 sends request to Target 06
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'b0050000-0000-0000-0000-000000000005'; -- Target 05
  v_req := public.send_family_connection_request('NV-B006-0000', 'Friend');
  v_req_id := (v_req->>'id')::uuid;

  -- Target 05 cancels the request
  UPDATE public.family_connection_requests
  SET status = 'cancelled'
  WHERE id = v_req_id;

  -- Reciprocal attempt: Target 06 tries to send request to Target 05
  SET LOCAL "request.jwt.claim.sub" TO 'b0060000-0000-0000-0000-000000000006'; -- Target 06
  BEGIN
    PERFORM public.send_family_connection_request('NV-B005-0000', 'Friend');
  EXCEPTION
    WHEN SQLSTATE 'P0004' THEN
      v_blocked := true;
  END;

  ASSERT v_blocked = true, 'Test 23 Failed: Reciprocal request was not blocked by 24h pair cooldown';
  RAISE NOTICE 'Test 23 Passed: Reciprocal requests remain strictly blocked during active 24-hour pair cooldown.';
END;
$$;

ROLLBACK;
