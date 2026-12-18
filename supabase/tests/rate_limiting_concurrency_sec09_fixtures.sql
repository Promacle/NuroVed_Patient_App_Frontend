-- =============================================================================
-- Test Fixtures: supabase/tests/rate_limiting_concurrency_sec09_fixtures.sql
-- Description: Isolated, collision-resistant test fixtures for SEC-09 concurrent verification.
-- Namespace:   UUID prefix '9900000X-...' and '990100XX-...'
--              NuroVed ID prefix 'NV-9900-000X' and 'NV-9901-00XX'
-- =============================================================================

RESET ROLE;

-- 1. Preflight Collision Guard: Fail closed before ANY insertion if namespace exists
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM auth.users
    WHERE id::text LIKE '9900000%'
       OR id::text LIKE '990100%'
       OR email LIKE 'conc_%@nuroved.test'
  ) OR EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id::text LIKE '9900000%'
       OR id::text LIKE '990100%'
       OR (('NV-' || substr(upper(replace(id::text, '-', '')), 1, 4) || '-' || substr(upper(replace(id::text, '-', '')), 5, 4)) LIKE 'NV-9900-%')
       OR (('NV-' || substr(upper(replace(id::text, '-', '')), 1, 4) || '-' || substr(upper(replace(id::text, '-', '')), 5, 4)) LIKE 'NV-9901-%')
       OR phone LIKE '+9199991%'
       OR phone LIKE '+9199992%'
  ) OR EXISTS (
    SELECT 1 FROM public.medical_records
    WHERE id = '99000001-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid
       OR user_id::text LIKE '9900000%'
       OR storage_path LIKE '99000001-%'
  ) OR EXISTS (
    SELECT 1 FROM public.care_access_grants
    WHERE id = '99000004-dddd-dddd-dddd-dddddddddddd'::uuid
       OR patient_id::text LIKE '9900000%'
       OR grantee_id::text LIKE '9900000%'
  ) THEN
    RAISE EXCEPTION 'Collision detected: Test identities or identifiers already exist in database'
      USING ERRCODE = '23505';
  END IF;
END $$;

-- 2. Seed Core Test Users in auth.users with raw_user_meta_data
-- handle_new_user() automatically populates public.profiles with metadata.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('99000001-0000-0000-0000-000000000001'::uuid, 'conc_alice@nuroved.test', '{"name": "Conc Alice", "phone": "+919999100001", "date_of_birth": "1990-01-01"}'::jsonb),
  ('99000002-0000-0000-0000-000000000002'::uuid, 'conc_bob@nuroved.test', '{"name": "Conc Bob", "phone": "+919999100002", "date_of_birth": "1985-05-15"}'::jsonb),
  ('99000003-0000-0000-0000-000000000003'::uuid, 'conc_charlie@nuroved.test', '{"name": "Conc Charlie", "phone": "+919999100003", "date_of_birth": "1992-08-20"}'::jsonb),
  ('99000004-0000-0000-0000-000000000004'::uuid, 'conc_dr_dave@nuroved.test', '{"name": "Conc Dr Dave", "phone": "+919999100004", "date_of_birth": "1980-03-10"}'::jsonb),
  ('99000005-0000-0000-0000-000000000005'::uuid, 'conc_eve@nuroved.test', '{"name": "Conc Eve", "phone": "+919999100005", "date_of_birth": "1995-12-12"}'::jsonb);

-- 3. Verify and Synchronize Core Profiles (Strictly scoped by primary key, zero ON CONFLICT DO UPDATE)
UPDATE public.profiles SET
  name = CASE id
    WHEN '99000001-0000-0000-0000-000000000001'::uuid THEN 'Conc Alice'
    WHEN '99000002-0000-0000-0000-000000000002'::uuid THEN 'Conc Bob'
    WHEN '99000003-0000-0000-0000-000000000003'::uuid THEN 'Conc Charlie'
    WHEN '99000004-0000-0000-0000-000000000004'::uuid THEN 'Conc Dr Dave'
    WHEN '99000005-0000-0000-0000-000000000005'::uuid THEN 'Conc Eve'
  END,
  phone = CASE id
    WHEN '99000001-0000-0000-0000-000000000001'::uuid THEN '+919999100001'
    WHEN '99000002-0000-0000-0000-000000000002'::uuid THEN '+919999100002'
    WHEN '99000003-0000-0000-0000-000000000003'::uuid THEN '+919999100003'
    WHEN '99000004-0000-0000-0000-000000000004'::uuid THEN '+919999100004'
    WHEN '99000005-0000-0000-0000-000000000005'::uuid THEN '+919999100005'
  END,
  date_of_birth = CASE id
    WHEN '99000001-0000-0000-0000-000000000001'::uuid THEN '1990-01-01'::date
    WHEN '99000002-0000-0000-0000-000000000002'::uuid THEN '1985-05-15'::date
    WHEN '99000003-0000-0000-0000-000000000003'::uuid THEN '1992-08-20'::date
    WHEN '99000004-0000-0000-0000-000000000004'::uuid THEN '1980-03-10'::date
    WHEN '99000005-0000-0000-0000-000000000005'::uuid THEN '1995-12-12'::date
  END
WHERE id IN (
  '99000001-0000-0000-0000-000000000001'::uuid,
  '99000002-0000-0000-0000-000000000002'::uuid,
  '99000003-0000-0000-0000-000000000003'::uuid,
  '99000004-0000-0000-0000-000000000004'::uuid,
  '99000005-0000-0000-0000-000000000005'::uuid
);

-- 4. Seed 50 Target Users for Outgoing Connection Requests (NV-9901-0001 to NV-9901-0050)
-- Direct INSERT into auth.users triggers handle_new_user() to populate public.profiles.
DO $$
DECLARE
  v_i integer;
  v_uid uuid;
  v_email text;
  v_name text;
  v_phone text;
BEGIN
  FOR v_i IN 1..50 LOOP
    v_uid := ('990100' || pg_catalog.to_char(v_i, 'FM00') || '-0000-0000-0000-' || pg_catalog.to_char(v_i, 'FM000000000000'))::uuid;
    v_email := 'conc_target_' || pg_catalog.to_char(v_i, 'FM00') || '@nuroved.test';
    v_name := 'Conc Target ' || pg_catalog.to_char(v_i, 'FM00');
    v_phone := '+9199992' || pg_catalog.to_char(v_i, 'FM00000');

    INSERT INTO auth.users (id, email, raw_user_meta_data)
    VALUES (v_uid, v_email, pg_catalog.jsonb_build_object(
      'name', v_name,
      'phone', v_phone,
      'date_of_birth', '1991-01-01'
    ));
  END LOOP;
END $$;

-- 5. Seed Medical Record for Alice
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
  '99000001-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid,
  '99000001-0000-0000-0000-000000000001'::uuid,
  'Conc Alice Baseline Glucose',
  'Lab Report',
  '2026-11-01'::date,
  '99000001-0000-0000-0000-000000000001/99000001-0000-0000-0000-000000000001/99000001-aaaa-aaaa-aaaa-aaaaaaaaaaaa/glucose.pdf',
  'glucose.pdf'
);

-- 6. Seed Care Access Grant for Dr Dave to Alice's records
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
  '99000004-dddd-dddd-dddd-dddddddddddd'::uuid,
  '99000001-0000-0000-0000-000000000001'::uuid,
  '99000004-0000-0000-0000-000000000004'::uuid,
  'conc_dr_dave@nuroved.test',
  'Conc Dr Dave',
  'view_only',
  ARRAY['medical_records']::text[],
  'Consultation',
  'active',
  clock_timestamp() + interval '30 days'
);
