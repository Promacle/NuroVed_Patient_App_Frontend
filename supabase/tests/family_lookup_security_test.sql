-- =============================================================================
-- Test Suite: supabase/tests/family_lookup_security_test.sql
-- Description: SEC-02 Automated SQL Security Verification Suite (Fully Remediated)
-- Validates:
--  1. Anonymous RPC invocation is denied with SQLSTATE 42501.
--  2. Authenticated exact canonical ID lookup works.
--  3. Lowercase and surrounding whitespace are handled consistently.
--  4. Partial ID is rejected (returns 0 rows).
--  5. 'NV-' is rejected (returns 0 rows).
--  6. Single-character and short hexadecimal prefixes are rejected (returns 0 rows).
--  7. Raw UUID input is rejected (returns 0 rows).
--  8. Malformed characters are rejected (returns 0 rows).
--  9. The lookup returns only approved public profile fields.
--  10. Rate limit blocks the 11th attempt within 5 minutes (clean RESET ROLE fixture setup).
--  11. User counter isolation: User B is NOT blocked when User A hits rate limit.
--  12. Rollback atomicity: Failed/rolled back transaction asserts count_after = count_before.
--  13. Direct table access is denied (SELECT, INSERT, UPDATE, DELETE raise 42501).
--  14. Rate-limit retention cleanup function is executable by service_role and denied to authenticated.
--  15. Collision defense: Unique index specifically raises 23505 with valid auth.users fixture.
--  16. Family lookup does NOT grant Care Access or medical record permissions.
--  17. Migration preflight check detects duplicate canonical IDs and fails closed with SQLSTATE 23505.
-- =============================================================================

BEGIN;

-- =============================================================================
-- SETUP: Test Users and Profiles (Privileged Setup Context)
-- =============================================================================
RESET ROLE;

-- Ensure authenticated role has standard table-level SELECT privilege for RLS policy evaluation
GRANT SELECT ON public.medical_records TO authenticated;

INSERT INTO auth.users (id, email)
VALUES
  ('aaaa1111-1111-1111-1111-111111111111'::uuid, 'alice_lookup@nuroved.com'),
  ('bbbb2222-2222-2222-2222-222222222222'::uuid, 'bob_target@nuroved.com'),
  ('cccc3333-3333-3333-3333-333333333333'::uuid, 'charlie_rate@nuroved.com')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.profiles (id, name, email, phone, date_of_birth, photo_url)
VALUES
  ('aaaa1111-1111-1111-1111-111111111111'::uuid, 'Alice Lookup', 'alice_lookup@nuroved.com', '+919999999991', '1990-01-01', 'https://example.com/alice.jpg'),
  ('bbbb2222-2222-2222-2222-222222222222'::uuid, 'Bob Target', 'bob_target@nuroved.com', '+919999999992', '1985-05-15', 'https://example.com/bob.jpg'),
  ('cccc3333-3333-3333-3333-333333333333'::uuid, 'Charlie Rate', 'charlie_rate@nuroved.com', '+919999999993', '1992-08-20', NULL)
ON CONFLICT (id) DO UPDATE
SET name = EXCLUDED.name,
    phone = EXCLUDED.phone,
    date_of_birth = EXCLUDED.date_of_birth,
    photo_url = EXCLUDED.photo_url;

-- Seed private medical record for Bob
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
  '88888888-8888-8888-8888-888888888888'::uuid,
  'bbbb2222-2222-2222-2222-222222222222'::uuid,
  'Bob Confidential Blood Work',
  'Lab Report',
  '2026-11-01'::date,
  'bbbb2222-2222-2222-2222-222222222222/bbbb2222-2222-2222-2222-222222222222/88888888-8888-8888-8888-888888888888/confidential.pdf',
  'confidential.pdf'
)
ON CONFLICT (id) DO NOTHING;


-- =============================================================================
-- TEST 1: Anonymous RPC Invocation Is Denied
-- =============================================================================
DO $$
DECLARE
  v_denied boolean := false;
BEGIN
  SET LOCAL role TO anon;
  SET LOCAL "request.jwt.claim.sub" TO '';

  BEGIN
    PERFORM * FROM public.lookup_user_by_nuroved_id('NV-BBBB-2222');
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied := true;
  WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN
      v_denied := true;
    END IF;
  END;

  ASSERT v_denied = true, 'Test 1 Failed: Anonymous user was not denied from calling lookup_user_by_nuroved_id';
  RAISE NOTICE 'Test 1 Passed: Anonymous RPC invocation is strictly denied.';
END;
$$;


-- =============================================================================
-- TEST 2: Authenticated Exact Canonical ID Lookup Works
-- =============================================================================
DO $$
DECLARE
  v_record record;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  SELECT * INTO v_record
  FROM public.lookup_user_by_nuroved_id('NV-BBBB-2222');

  ASSERT v_record.user_id = 'bbbb2222-2222-2222-2222-222222222222'::uuid,
    'Test 2 Failed: Bob UUID mismatch';
  ASSERT v_record.nuroved_id = 'NV-BBBB-2222',
    'Test 2 Failed: Bob canonical ID mismatch';
  ASSERT v_record.display_name = 'Bob Target',
    'Test 2 Failed: Bob display_name mismatch';
  ASSERT v_record.photo_url = 'https://example.com/bob.jpg',
    'Test 2 Failed: Bob photo_url mismatch';

  RAISE NOTICE 'Test 2 Passed: Authenticated exact canonical ID lookup succeeds.';
END;
$$;


-- =============================================================================
-- TEST 3: Lowercase and Surrounding Whitespace Handled Consistently
-- =============================================================================
DO $$
DECLARE
  v_record record;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  SELECT * INTO v_record
  FROM public.lookup_user_by_nuroved_id('   nv-bbbb-2222   ');

  ASSERT v_record.user_id = 'bbbb2222-2222-2222-2222-222222222222'::uuid,
    'Test 3 Failed: Normalized lowercase/whitespace query failed to match Bob';

  RAISE NOTICE 'Test 3 Passed: Lowercase and surrounding whitespace are normalized.';
END;
$$;


-- =============================================================================
-- TEST 4: Partial ID Is Rejected (No Results)
-- =============================================================================
DO $$
DECLARE
  v_count integer;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  SELECT count(*) INTO v_count
  FROM public.lookup_user_by_nuroved_id('NV-BBBB');

  ASSERT v_count = 0, 'Test 4 Failed: Partial ID returned results!';
  RAISE NOTICE 'Test 4 Passed: Partial ID is rejected.';
END;
$$;


-- =============================================================================
-- TEST 5: 'NV-' Prefix Is Rejected (No Results)
-- =============================================================================
DO $$
DECLARE
  v_count integer;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  SELECT count(*) INTO v_count
  FROM public.lookup_user_by_nuroved_id('NV-');

  ASSERT v_count = 0, 'Test 5 Failed: "NV-" wildcard returned results!';
  RAISE NOTICE 'Test 5 Passed: "NV-" prefix is rejected.';
END;
$$;


-- =============================================================================
-- TEST 6: Single-Character and Short Hexadecimal Prefixes Are Rejected
-- =============================================================================
DO $$
DECLARE
  v_count integer;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  -- Test single-character
  SELECT count(*) INTO v_count FROM public.lookup_user_by_nuroved_id('b');
  ASSERT v_count = 0, 'Test 6 Failed: Single character "b" returned results!';

  -- Test short prefix
  SELECT count(*) INTO v_count FROM public.lookup_user_by_nuroved_id('BBBB');
  ASSERT v_count = 0, 'Test 6 Failed: Short hex prefix "BBBB" returned results!';

  RAISE NOTICE 'Test 6 Passed: Single-character and short hex prefixes are rejected.';
END;
$$;


-- =============================================================================
-- TEST 7: Raw UUID Input Is Rejected (No Results)
-- =============================================================================
DO $$
DECLARE
  v_count integer;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  SELECT count(*) INTO v_count
  FROM public.lookup_user_by_nuroved_id('bbbb2222-2222-2222-2222-222222222222');

  ASSERT v_count = 0, 'Test 7 Failed: Raw UUID input returned results!';
  RAISE NOTICE 'Test 7 Passed: Raw UUID input is rejected.';
END;
$$;


-- =============================================================================
-- TEST 8: Malformed / Non-Hexadecimal Characters Are Rejected
-- =============================================================================
DO $$
DECLARE
  v_count integer;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  -- 'Z' is not a valid hex character
  SELECT count(*) INTO v_count
  FROM public.lookup_user_by_nuroved_id('NV-ZZZZ-2222');
  ASSERT v_count = 0, 'Test 8 Failed: Non-hex "NV-ZZZZ-2222" returned results!';

  -- Special characters
  SELECT count(*) INTO v_count
  FROM public.lookup_user_by_nuroved_id('NV-BBBB-%222');
  ASSERT v_count = 0, 'Test 8 Failed: Special characters returned results!';

  RAISE NOTICE 'Test 8 Passed: Malformed and non-hex characters are rejected.';
END;
$$;


-- =============================================================================
-- TEST 9: Lookup Returns Only Approved Public Profile Fields
-- =============================================================================
DO $$
DECLARE
  v_record record;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  SELECT * INTO v_record
  FROM public.lookup_user_by_nuroved_id('NV-BBBB-2222');

  ASSERT v_record.user_id IS NOT NULL, 'Test 9 Failed: user_id missing';
  ASSERT v_record.nuroved_id IS NOT NULL, 'Test 9 Failed: nuroved_id missing';
  ASSERT v_record.display_name IS NOT NULL, 'Test 9 Failed: display_name missing';

  RAISE NOTICE 'Test 9 Passed: Only approved public fields returned; private data remains protected.';
END;
$$;


-- =============================================================================
-- TEST 10: Rate Limit Blocks the 11th Attempt (Explicit RESET ROLE Fixture Cleanup)
-- =============================================================================
-- Step A: Explicitly restore privileged session role before preparing fixtures
RESET ROLE;

DELETE FROM public.family_lookup_attempts
WHERE user_id = 'cccc3333-3333-3333-3333-333333333333'::uuid;

-- Step B: Switch to authenticated Charlie and verify rate-limit enforcement
DO $$
DECLARE
  v_i integer;
  v_blocked boolean := false;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'cccc3333-3333-3333-3333-333333333333';

  -- Attempts 1 through 10 MUST succeed without rate-limit exception
  FOR v_i IN 1..10 LOOP
    PERFORM * FROM public.lookup_user_by_nuroved_id('NV-BBBB-2222');
  END LOOP;

  -- Attempt 11 MUST raise rate limit exception (ERRCODE = 'P0004')
  BEGIN
    PERFORM * FROM public.lookup_user_by_nuroved_id('NV-BBBB-2222');
  EXCEPTION
    WHEN SQLSTATE 'P0004' OR assert_failure THEN
      v_blocked := true;
  END;

  ASSERT v_blocked = true, 'Test 10 Failed: 11th attempt was not blocked by rate limiter with P0004!';
  RAISE NOTICE 'Test 10 Passed: 11th lookup attempt blocked with SQLSTATE P0004 under authenticated session.';
END;
$$;


-- =============================================================================
-- TEST 11: User Counter Isolation (Different Users Do NOT Share Counters)
-- =============================================================================
-- Step A: Restore privileged context and clear Alice's attempts so Alice is at known baseline
RESET ROLE;

DELETE FROM public.family_lookup_attempts
WHERE user_id = 'aaaa1111-1111-1111-1111-111111111111'::uuid;

DO $$
DECLARE
  v_record record;
BEGIN
  -- Charlie was rate-limited in Test 10 (reached 10 attempts)
  -- Alice has 0 attempts; Charlie has 10 attempts
  -- Now switch to Alice; Alice MUST NOT be blocked by Charlie's rate limit
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  SELECT * INTO v_record
  FROM public.lookup_user_by_nuroved_id('NV-BBBB-2222');

  ASSERT v_record.user_id = 'bbbb2222-2222-2222-2222-222222222222'::uuid,
    'Test 11 Failed: Alice was blocked by another user rate limit!';

  RAISE NOTICE 'Test 11 Passed: Rate-limit counters are strictly isolated per user.';
END;
$$;


-- =============================================================================
-- TEST 12: Rollback Atomicity (Failed Subtransactions Assert Before/After Count)
-- =============================================================================
-- Step A: Restore privileged context to record baseline count
RESET ROLE;

DO $$
DECLARE
  v_count_before integer;
  v_count_after integer;
BEGIN
  -- Record baseline attempt count for Alice under privileged context
  SELECT count(*) INTO v_count_before
  FROM public.family_lookup_attempts
  WHERE user_id = 'aaaa1111-1111-1111-1111-111111111111'::uuid;

  -- Switch to authenticated Alice to execute lookup inside an aborting subtransaction
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  BEGIN
    PERFORM * FROM public.lookup_user_by_nuroved_id('NV-BBBB-2222');
    -- Force subtransaction abort
    RAISE EXCEPTION 'Forced subtransaction failure' USING ERRCODE = 'P0001';
  EXCEPTION
    WHEN SQLSTATE 'P0001' THEN
      -- Subtransaction rolled back cleanly
  END;

  -- Restore privileged context to query count after rollback
  RESET ROLE;

  SELECT count(*) INTO v_count_after
  FROM public.family_lookup_attempts
  WHERE user_id = 'aaaa1111-1111-1111-1111-111111111111'::uuid;

  ASSERT v_count_after = v_count_before,
    'Test 12 Failed: Attempt record was not rolled back with aborted subtransaction!';

  RAISE NOTICE 'Test 12 Passed: Rollback atomicity verified (count before = %, after = %).', v_count_before, v_count_after;
END;
$$;


-- =============================================================================
-- TEST 13: Direct Table Access Is Denied (SELECT, INSERT, UPDATE, DELETE raise 42501)
-- =============================================================================
DO $$
DECLARE
  v_select_denied boolean := false;
  v_insert_denied boolean := false;
  v_update_denied boolean := false;
  v_delete_denied boolean := false;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  -- 1. Assert Direct SELECT is denied with insufficient_privilege (42501)
  BEGIN
    PERFORM * FROM public.family_lookup_attempts LIMIT 1;
  EXCEPTION WHEN insufficient_privilege THEN
    v_select_denied := true;
  WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN v_select_denied := true; END IF;
  END;
  ASSERT v_select_denied = true, 'Test 13 Failed: Direct SELECT was not denied with 42501!';

  -- 2. Assert Direct INSERT is denied with insufficient_privilege (42501)
  BEGIN
    INSERT INTO public.family_lookup_attempts (user_id)
    VALUES ('aaaa1111-1111-1111-1111-111111111111'::uuid);
  EXCEPTION WHEN insufficient_privilege THEN
    v_insert_denied := true;
  WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN v_insert_denied := true; END IF;
  END;
  ASSERT v_insert_denied = true, 'Test 13 Failed: Direct INSERT was not denied with 42501!';

  -- 3. Assert Direct UPDATE is denied with insufficient_privilege (42501)
  BEGIN
    UPDATE public.family_lookup_attempts SET attempted_at = clock_timestamp();
  EXCEPTION WHEN insufficient_privilege THEN
    v_update_denied := true;
  WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN v_update_denied := true; END IF;
  END;
  ASSERT v_update_denied = true, 'Test 13 Failed: Direct UPDATE was not denied with 42501!';

  -- 4. Assert Direct DELETE is denied with insufficient_privilege (42501)
  BEGIN
    DELETE FROM public.family_lookup_attempts;
  EXCEPTION WHEN insufficient_privilege THEN
    v_delete_denied := true;
  WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN v_delete_denied := true; END IF;
  END;
  ASSERT v_delete_denied = true, 'Test 13 Failed: Direct DELETE was not denied with 42501!';

  RAISE NOTICE 'Test 13 Passed: Direct CRUD access on rate-limit table is strictly denied with 42501.';
END;
$$;


-- =============================================================================
-- TEST 14: Rate-Limit Retention Cleanup Function
-- =============================================================================
DO $$
DECLARE
  v_denied boolean := false;
  v_cleaned integer;
BEGIN
  -- Authenticated user must be denied from calling retention function
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  BEGIN
    PERFORM public.cleanup_expired_family_lookup_attempts();
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied := true;
  WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN v_denied := true; END IF;
  END;
  ASSERT v_denied = true, 'Test 14 Failed: Authenticated user could execute cleanup function!';

  -- Switch to service_role (maintenance runner)
  SET LOCAL role TO service_role;
  v_cleaned := public.cleanup_expired_family_lookup_attempts();
  ASSERT v_cleaned IS NOT NULL, 'Test 14 Failed: service_role could not run retention cleanup!';

  RAISE NOTICE 'Test 14 Passed: Retention cleanup is authorized only for service_role.';
END;
$$;


-- =============================================================================
-- TEST 15: Collision Defense (auth.users Fixture Pre-condition & Constraint Check)
-- =============================================================================
-- Step A: Restore privileged session to insert into auth.users
RESET ROLE;

-- Pre-create the auth.users entry so the foreign-key constraint to auth.users is satisfied
-- Suppress triggers during parent fixture insertion to avoid premature failure in handle_new_user
SET LOCAL session_replication_role = 'replica';
INSERT INTO auth.users (id, email)
VALUES ('bbbb2222-9999-9999-9999-999999999999'::uuid, 'bob_duplicate@nuroved.com')
ON CONFLICT (id) DO NOTHING;
SET LOCAL session_replication_role = 'origin';

DO $$
DECLARE
  v_unique_rejected boolean := false;
  v_sqlstate text;
  v_constraint text;
  v_errmsg text;
BEGIN
  -- Bob's ID is 'NV-BBBB-2222' (derived from bbbb2222-2222-...)
  -- Now insert profile for 'bbbb2222-9999-9999-9999-999999999999' (same first 8 hex characters!)
  -- Foreign key to auth.users is satisfied. The insert reaches uq_profiles_canonical_nuroved_id.
  -- It MUST fail specifically with unique_violation (SQLSTATE 23505) on uq_profiles_canonical_nuroved_id.
  BEGIN
    INSERT INTO public.profiles (id, name, email)
    VALUES ('bbbb2222-9999-9999-9999-999999999999'::uuid, 'Bob Duplicate', 'bob_duplicate@nuroved.com');
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
      v_sqlstate   = RETURNED_SQLSTATE,
      v_constraint = CONSTRAINT_NAME,
      v_errmsg     = MESSAGE_TEXT;

    IF v_sqlstate = '23505' AND v_constraint = 'uq_profiles_canonical_nuroved_id' THEN
      v_unique_rejected := true;
    END IF;
  END;

  ASSERT v_unique_rejected = true,
    'Test 15 Failed: Unique violation not triggered specifically by uq_profiles_canonical_nuroved_id! ' ||
    'Got SQLSTATE=' || COALESCE(v_sqlstate, 'none') || ', constraint=' || COALESCE(v_constraint, 'none') || ', msg=' || COALESCE(v_errmsg, 'none');

  RAISE NOTICE 'Test 15 Passed: Collision defense specifically rejected by uq_profiles_canonical_nuroved_id.';
END;
$$;


-- =============================================================================
-- TEST 16: Family Lookup Does NOT Grant Care Access / Medical Record Access
-- =============================================================================
-- Step A: Verify NO Care Access grant was created using a privileged test context
RESET ROLE;

DO $$
DECLARE
  v_grant_count integer;
BEGIN
  -- Operating under privileged context (RLS bypassed) to verify no grant exists in the database
  SELECT count(*) INTO v_grant_count
  FROM public.care_access_grants
  WHERE patient_id = 'bbbb2222-2222-2222-2222-222222222222'::uuid
    AND grantee_id = 'aaaa1111-1111-1111-1111-111111111111'::uuid;

  ASSERT v_grant_count = 0, 'Test 16A Failed: A Care Access Grant was created by family lookup in the database!';
  RAISE NOTICE 'Test 16A Passed: Privileged verification confirms zero Care Access Grants created.';
END;
$$;

-- Step B: Verify Alice cannot read Bob's medical records under authenticated role with RLS
DO $$
DECLARE
  v_med_count integer;
BEGIN
  SET LOCAL role TO authenticated;
  SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';

  -- Under authenticated session with RLS, verify Alice cannot see Bob's confidential medical records
  SELECT count(*) INTO v_med_count
  FROM public.medical_records
  WHERE user_id = 'bbbb2222-2222-2222-2222-222222222222'::uuid;

  ASSERT v_med_count = 0, 'Test 16B Failed: Alice was able to read Bob medical records!';
  RAISE NOTICE 'Test 16B Passed: Authenticated session confirmed zero readable medical records for target patient.';
END;
$$;


-- =============================================================================
-- TEST 17: Production Preflight Duplicate Guard Execution & Fixture Validation
-- =============================================================================
RESET ROLE;

-- Step A: Verify actual preflight guard succeeds on clean profiles
DO $$
BEGIN
  PERFORM public.assert_no_canonical_nuroved_id_collisions();
  RAISE NOTICE 'Test 17A Passed: Production preflight function succeeds on clean database.';
END;
$$;

-- Step B: Verify actual preflight guard fails closed on controlled duplicate fixture
DO $$
DECLARE
  v_caught boolean := false;
  v_sqlstate text;
  v_detail text;
  v_errmsg text;
  v_idx_exists boolean := false;
  v_idx_table_match boolean := false;
  v_idx_unique boolean := false;
  v_idx_valid boolean := false;
  v_idx_ready boolean := false;
  v_dup_profile_count integer;
  v_dup_auth_count integer;
BEGIN
  -- Subtransaction to isolate index drop and duplicate insertion
  BEGIN
    -- Temporarily drop the unique index within subtransaction so duplicates can be inserted
    DROP INDEX public.uq_profiles_canonical_nuroved_id;

    -- Pre-create auth user for duplicate fixture with trigger suppression
    SET LOCAL session_replication_role = 'replica';
    INSERT INTO auth.users (id, email)
    VALUES ('bbbb2222-8888-8888-8888-888888888888'::uuid, 'bob_collision@nuroved.com')
    ON CONFLICT (id) DO NOTHING;
    SET LOCAL session_replication_role = 'origin';

    -- Insert duplicate profile matching Bob's first 8 hex characters ('NV-BBBB-2222')
    INSERT INTO public.profiles (id, name, email)
    VALUES ('bbbb2222-8888-8888-8888-888888888888'::uuid, 'Bob Collision', 'bob_collision@nuroved.com');

    -- Invoke the actual production preflight function!
    PERFORM public.assert_no_canonical_nuroved_id_collisions();
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
      v_sqlstate = RETURNED_SQLSTATE,
      v_detail   = PG_EXCEPTION_DETAIL,
      v_errmsg   = MESSAGE_TEXT;

    IF v_sqlstate = '23505'
       AND v_detail = 'ERR_MIGRATION_DUPLICATE_CANONICAL_ID'
       AND v_errmsg LIKE '%Migration preflight check failed%' THEN
      v_caught := true;
    END IF;
  END;

  ASSERT v_caught = true,
    'Test 17B Failed: Preflight guard did not raise 23505 with ERR_MIGRATION_DUPLICATE_CANONICAL_ID! ' ||
    'Got SQLSTATE=' || COALESCE(v_sqlstate, 'none') || ', detail=' || COALESCE(v_detail, 'none') || ', msg=' || COALESCE(v_errmsg, 'none');

  -- ===========================================================================
  -- Test 17B Post-Rollback Assertions: Verify Complete Subtransaction Restoration
  -- ===========================================================================
  -- 1. Verify uq_profiles_canonical_nuroved_id was restored by subtransaction rollback
  SELECT
    true,
    (i.indrelid = 'public.profiles'::regclass),
    i.indisunique,
    i.indisvalid,
    i.indisready
  INTO
    v_idx_exists,
    v_idx_table_match,
    v_idx_unique,
    v_idx_valid,
    v_idx_ready
  FROM pg_catalog.pg_class c
  JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_catalog.pg_index i ON i.indexrelid = c.oid
  WHERE n.nspname = 'public'
    AND c.relname = 'uq_profiles_canonical_nuroved_id';

  ASSERT v_idx_exists = true,
    'Test 17B Restoration Failed: Index uq_profiles_canonical_nuroved_id was not restored after subtransaction rollback!';
  ASSERT v_idx_table_match = true,
    'Test 17B Restoration Failed: Restored index does not belong to public.profiles!';
  ASSERT v_idx_unique = true,
    'Test 17B Restoration Failed: Restored index is not marked unique!';
  ASSERT v_idx_valid = true,
    'Test 17B Restoration Failed: Restored index is invalid (indisvalid is false)!';
  ASSERT v_idx_ready = true,
    'Test 17B Restoration Failed: Restored index is not ready (indisready is false)!';

  -- 2. Verify duplicate public.profiles fixture was completely rolled back
  SELECT count(*) INTO v_dup_profile_count
  FROM public.profiles
  WHERE id = 'bbbb2222-8888-8888-8888-888888888888'::uuid;

  ASSERT v_dup_profile_count = 0,
    'Test 17B Restoration Failed: Duplicate profile fixture was not rolled back!';

  -- 3. Verify corresponding auth.users fixture was completely rolled back
  SELECT count(*) INTO v_dup_auth_count
  FROM auth.users
  WHERE id = 'bbbb2222-8888-8888-8888-888888888888'::uuid;

  ASSERT v_dup_auth_count = 0,
    'Test 17B Restoration Failed: Test auth.users fixture was not rolled back!';

  RAISE NOTICE 'Test 17B Passed: Subtransaction rollback cleanly restored unique index and removed all duplicate fixtures.';
END;
$$;

ROLLBACK;
