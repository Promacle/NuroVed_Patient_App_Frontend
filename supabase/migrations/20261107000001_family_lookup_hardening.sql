-- =============================================================================
-- Migration: 20261107000001_family_lookup_hardening.sql
-- Description: SEC-02 Phase 1: Backend Family Lookup Security Remediation (Hardened).
--              - Enforces authenticated execution with SQLSTATE 42501.
--              - Minimal safe search_path = pg_catalog, pg_temp with full qualification.
--              - Valid PostgreSQL normalization using COALESCE with pg_catalog.upper/btrim.
--              - Exact canonical hexadecimal format validation (^NV-[0-9A-F]{4}-[0-9A-F]{4}$).
--              - Prevents silent collision return by failing closed with SQLSTATE 40903 if duplicates exist.
--              - Unique functional B-tree index on canonical NuroVed ID.
--              - Concurrency-safe per-user advisory-locked rate limiting (10 / 5 min).
--              - Per-user expired attempt cleanup and dedicated administrative retention function.
--              - Complete privilege lockdown (REVOKE PUBLIC, anon; GRANT authenticated).
-- =============================================================================

-- =============================================================================
-- 1. Rate Limiting Table & Access Lockdown
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.family_lookup_attempts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  attempted_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

-- Index for efficient rolling window queries
CREATE INDEX IF NOT EXISTS idx_lookup_attempts_user_window
  ON public.family_lookup_attempts(user_id, attempted_at DESC);

-- Enable RLS and lock down direct table access from any client
ALTER TABLE public.family_lookup_attempts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "no_direct_access_attempts" ON public.family_lookup_attempts;
CREATE POLICY "no_direct_access_attempts"
  ON public.family_lookup_attempts
  FOR ALL
  USING (false);

-- Revoke all direct privileges from PUBLIC, anon, and authenticated roles
REVOKE ALL ON TABLE public.family_lookup_attempts FROM PUBLIC, anon, authenticated;


-- =============================================================================
-- 2. Migration Preflight Check: Reusable Duplicate Detection Guard
-- =============================================================================
-- Reusable function that checks for existing duplicate canonical NuroVed IDs in public.profiles.
-- Fails closed with SQLSTATE 23505 if collisions exist.
CREATE OR REPLACE FUNCTION public.assert_no_canonical_nuroved_id_collisions()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_dup_record record;
  v_details text := '';
BEGIN
  FOR v_dup_record IN
    SELECT
      ('NV-' || pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(p.id::text, '-', '')), 1, 4) || '-' ||
       pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(p.id::text, '-', '')), 5, 4)) AS canonical_id,
      pg_catalog.count(*) AS dup_count,
      pg_catalog.string_agg(p.id::text, ', ' ORDER BY p.id) AS user_ids
    FROM public.profiles p
    GROUP BY 1
    HAVING pg_catalog.count(*) > 1
  LOOP
    v_details := v_details || '[' || v_dup_record.canonical_id || ': count=' || v_dup_record.dup_count || ', users=(' || v_dup_record.user_ids || ')] ';
  END LOOP;

  IF v_details <> '' THEN
    RAISE EXCEPTION 'Migration preflight check failed: duplicate canonical NuroVed IDs exist in public.profiles. Aborting unique index creation. Collisions: %', v_details
      USING ERRCODE = '23505', DETAIL = 'ERR_MIGRATION_DUPLICATE_CANONICAL_ID';
  END IF;
END;
$$;

-- Assign ownership and restrict execution to administrative roles
ALTER FUNCTION public.assert_no_canonical_nuroved_id_collisions() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.assert_no_canonical_nuroved_id_collisions() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assert_no_canonical_nuroved_id_collisions() TO postgres, service_role;

-- Execute preflight check before index creation
SELECT public.assert_no_canonical_nuroved_id_collisions();


-- =============================================================================
-- 3. Unique Functional Index for Exact Canonical NuroVed ID Matching
-- =============================================================================
-- Enforces database-level uniqueness across profiles for the canonical NuroVed ID.
-- Uses the exact same canonical expression as the lookup RPC.
-- Validates existing index definition and uniqueness if the index already exists.
DO $$
DECLARE
  v_index_exists boolean := false;
  v_indrelid oid;
  v_is_unique boolean;
  v_is_valid boolean;
  v_is_ready boolean;
  v_indnatts smallint;
  v_indnkeyatts smallint;
  v_is_not_partial boolean;
  v_indexprs text;
  v_clean_expr text;
BEGIN
  -- 1. Inspect PostgreSQL system catalogs for existing index with target name in public schema
  SELECT
    true,
    i.indrelid,
    i.indisunique,
    i.indisvalid,
    i.indisready,
    i.indnatts,
    i.indnkeyatts,
    (i.indpred IS NULL),
    pg_catalog.pg_get_expr(i.indexprs, i.indrelid)
  INTO
    v_index_exists,
    v_indrelid,
    v_is_unique,
    v_is_valid,
    v_is_ready,
    v_indnatts,
    v_indnkeyatts,
    v_is_not_partial,
    v_indexprs
  FROM pg_catalog.pg_class c
  JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_catalog.pg_index i ON i.indexrelid = c.oid
  WHERE n.nspname = 'public'
    AND c.relname = 'uq_profiles_canonical_nuroved_id';

  IF v_index_exists IS TRUE THEN
    -- 2. Verify target table is public.profiles
    IF v_indrelid <> 'public.profiles'::regclass THEN
      RAISE EXCEPTION 'Index uq_profiles_canonical_nuroved_id exists on table %, expected public.profiles. Manual remediation required.',
        pg_catalog.regclass(v_indrelid)
        USING ERRCODE = '42P07', DETAIL = 'ERR_INDEX_WRONG_TABLE';
    END IF;

    -- 3. Verify uniqueness property
    IF v_is_unique IS NOT TRUE THEN
      RAISE EXCEPTION 'Index uq_profiles_canonical_nuroved_id exists but is not UNIQUE. Manual remediation required.'
        USING ERRCODE = '42P07', DETAIL = 'ERR_INDEX_NOT_UNIQUE';
    END IF;

    -- 4. Verify index validity and readiness
    IF v_is_valid IS NOT TRUE OR v_is_ready IS NOT TRUE THEN
      RAISE EXCEPTION 'Index uq_profiles_canonical_nuroved_id is invalid or not ready (indisvalid=%, indisready=%). Manual remediation required.',
        v_is_valid, v_is_ready
        USING ERRCODE = '42P07', DETAIL = 'ERR_INDEX_INVALID';
    END IF;

    -- 5. Verify attribute and key counts: exactly 1 key attribute and 1 total attribute
    IF v_indnatts <> 1 OR v_indnkeyatts <> 1 THEN
      RAISE EXCEPTION 'Index uq_profiles_canonical_nuroved_id has % attributes (% key), expected exactly 1 key attribute. Manual remediation required.',
        v_indnatts, v_indnkeyatts
        USING ERRCODE = '42P07', DETAIL = 'ERR_INDEX_ATTRIBUTE_COUNT_MISMATCH';
    END IF;

    -- 6. Verify it is not a partial index (indpred IS NULL)
    IF v_is_not_partial IS NOT TRUE THEN
      RAISE EXCEPTION 'Index uq_profiles_canonical_nuroved_id is a partial index with predicate. Expected non-partial index. Manual remediation required.'
        USING ERRCODE = '42P07', DETAIL = 'ERR_INDEX_PARTIAL_PREDICATE';
    END IF;

    -- 7. Verify index expression exists and strictly matches canonical formula
    IF v_indexprs IS NULL THEN
      RAISE EXCEPTION 'Index uq_profiles_canonical_nuroved_id is not an expression index. Manual remediation required.'
        USING ERRCODE = '42P07', DETAIL = 'ERR_INDEX_NOT_EXPRESSION';
    END IF;

    -- Normalize deparsed expression: lowercase, remove schema prefixes, whitespace, type casts, and parentheses
    v_clean_expr := pg_catalog.lower(v_indexprs);
    v_clean_expr := pg_catalog.regexp_replace(v_clean_expr, 'pg_catalog\.', '', 'g');
    v_clean_expr := pg_catalog.regexp_replace(v_clean_expr, '(public\.)?profiles\.', '', 'g');
    v_clean_expr := pg_catalog.regexp_replace(v_clean_expr, '\s+', '', 'g');
    v_clean_expr := pg_catalog.regexp_replace(v_clean_expr, '::text', '', 'g');
    v_clean_expr := pg_catalog.regexp_replace(v_clean_expr, '[\(\)]', '', 'g');

    -- Expected normalized form: 'nv-'||substrupperreplaceid,'-','',1,4||'-'||substrupperreplaceid,'-','',5,4
    IF v_clean_expr !~ '^''nv-''\|\|substrupperreplaceid,''-'','''',1,4\|\|''-''\|\|substrupperreplaceid,''-'','''',5,4$' THEN
      RAISE EXCEPTION 'Index uq_profiles_canonical_nuroved_id expression mismatch: expected canonical NV-XXXX-XXXX formula on id, got: %. Manual remediation required.',
        v_indexprs
        USING ERRCODE = '42P07', DETAIL = 'ERR_INDEX_DEFINITION_MISMATCH';
    END IF;

    RAISE NOTICE 'Index uq_profiles_canonical_nuroved_id already exists and matches expected canonical unique definition.';
  ELSE
    -- Index does not exist, create it
    CREATE UNIQUE INDEX uq_profiles_canonical_nuroved_id
      ON public.profiles (
        ('NV-' || pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(id::text, '-', '')), 1, 4) || '-' ||
         pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(id::text, '-', '')), 5, 4))
      );
  END IF;
END;
$$;


-- =============================================================================
-- 4. Hardened Atomic PostgreSQL Function: public.lookup_user_by_nuroved_id
-- =============================================================================
CREATE OR REPLACE FUNCTION public.lookup_user_by_nuroved_id(p_nuroved_id text)
RETURNS TABLE (
  user_id uuid,
  nuroved_id text,
  display_name text,
  photo_url text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
#variable_conflict use_column
DECLARE
  v_caller_id uuid;
  v_attempt_count integer;
  v_match_count integer;
  v_clean text;
BEGIN
  -- 1. Authorization Guard: Require authenticated user session
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501'; -- insufficient_privilege
  END IF;

  -- 2. Concurrency-Safe Rate Limiting: 10 attempts per rolling 5-minute window
  -- Acquire per-user transaction advisory lock (64-bit hashtextextended) to serialize concurrent attempts by same user
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('family_lookup_' || v_caller_id::text, 0));

  -- Clean up historical attempts older than 5 minutes for this user
  DELETE FROM public.family_lookup_attempts fla
  WHERE fla.user_id = v_caller_id
    AND fla.attempted_at < (pg_catalog.clock_timestamp() - interval '5 minutes');

  -- Count attempts in current rolling 5-minute window
  SELECT pg_catalog.count(*) INTO v_attempt_count
  FROM public.family_lookup_attempts fla
  WHERE fla.user_id = v_caller_id
    AND fla.attempted_at >= (pg_catalog.clock_timestamp() - interval '5 minutes');

  IF v_attempt_count >= 10 THEN
    RAISE EXCEPTION 'Rate limit exceeded: maximum 10 lookups per 5 minutes' USING ERRCODE = 'P0004';
  END IF;

  -- Record this lookup attempt
  INSERT INTO public.family_lookup_attempts (user_id, attempted_at)
  VALUES (v_caller_id, pg_catalog.clock_timestamp());

  -- 3. Strict Input Normalization and Hexadecimal Format Validation
  -- Note: COALESCE is a SQL language construct (not a pg_catalog function)
  v_clean := pg_catalog.upper(pg_catalog.btrim(COALESCE(p_nuroved_id, '')));

  -- Validate exact canonical hexadecimal format: NV-XXXX-XXXX ([0-9A-F])
  -- Incomplete, partial, short prefixes ('NV-', '0', 'a'), raw UUIDs, or non-hex characters fail closed
  IF v_clean !~ '^NV-[0-9A-F]{4}-[0-9A-F]{4}$' THEN
    RETURN; -- Fail closed: return empty result set
  END IF;

  -- 4. Collision Defense-in-Depth: Verify uniqueness before returning
  -- Uses the exact same canonical expression as the unique functional index
  SELECT pg_catalog.count(*) INTO v_match_count
  FROM public.profiles p
  WHERE
    ('NV-' || pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(p.id::text, '-', '')), 1, 4) || '-' ||
     pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(p.id::text, '-', '')), 5, 4)) = v_clean;

  IF v_match_count > 1 THEN
    RAISE EXCEPTION 'Identifier collision detected: multiple accounts match this ID. Manual support required.'
      USING ERRCODE = '40903', DETAIL = 'ERR_NUROVED_ID_COLLISION';
  END IF;

  IF v_match_count = 0 THEN
    RETURN; -- No matching patient
  END IF;

  -- 5. Exact Matching Only (No LIKE '%', no wildcard, no substring fallback)
  RETURN QUERY
  SELECT
    p.id AS user_id,
    ('NV-' || pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(p.id::text, '-', '')), 1, 4) || '-' ||
     pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(p.id::text, '-', '')), 5, 4)) AS nuroved_id,
    p.name AS display_name,
    p.photo_url AS photo_url
  FROM public.profiles p
  WHERE
    ('NV-' || pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(p.id::text, '-', '')), 1, 4) || '-' ||
     pg_catalog.substr(pg_catalog.upper(pg_catalog.replace(p.id::text, '-', '')), 5, 4)) = v_clean;
END;
$$;

-- Explicitly assign function ownership to postgres
ALTER FUNCTION public.lookup_user_by_nuroved_id(text) OWNER TO postgres;

-- Restrict execution privileges: revoke all from public/anon, grant only to authenticated
REVOKE ALL ON FUNCTION public.lookup_user_by_nuroved_id(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lookup_user_by_nuroved_id(text) TO authenticated;


-- =============================================================================
-- 5. Administrative Rate-Limit Retention Cleanup Function
-- =============================================================================
-- Note: Must be invoked periodically by a scheduled administrative worker (e.g. pg_cron or Edge Function cron)
CREATE OR REPLACE FUNCTION public.cleanup_expired_family_lookup_attempts()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_deleted integer;
BEGIN
  DELETE FROM public.family_lookup_attempts fla
  WHERE fla.attempted_at < (pg_catalog.clock_timestamp() - interval '1 hour');
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  RETURN v_deleted;
END;
$$;

-- Explicitly assign function ownership to postgres
ALTER FUNCTION public.cleanup_expired_family_lookup_attempts() OWNER TO postgres;

-- Restrict retention cleanup function to service_role (maintenance jobs only)
REVOKE ALL ON FUNCTION public.cleanup_expired_family_lookup_attempts() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_expired_family_lookup_attempts() TO service_role;
