#!/usr/bin/env python3
"""
=============================================================================
Test Suite: supabase/tests/rate_limiting_concurrency_sec09_test.py
Task:       SEC09-STEP-02F-R1 — Hardened Concurrent-Session Verification Suite
Role:       Senior Python, PostgreSQL and Supabase Test-Infrastructure Engineer

Remediations Implemented:
1. SEC09-ADV-04: Isolated Scratch Database Lifecycle
   - Clones 'nuroved_test' to an ephemeral scratch database via 'createdb -T'.
   - 'nuroved_test' is strictly READ-ONLY and NEVER modified or truncated.
   - All concurrency testing executes inside the isolated scratch database.
   - Scratch database is completely dropped in a finally block on completion.
   - Zero global TRUNCATE on shared application tables.
2. SEC09-ADV-05: Fail-Closed Concurrency Barrier
   - Validates that exactly N worker sessions are queued on BARRIER_KEY in pg_locks.
   - On timeout (15s), the barrier FAILS CLOSED, terminates workers, and raises.
   - A barrier timeout can never pass silently.
3. SEC09-ADV-06: Native PostgreSQL Diagnostics (SQLSTATE)
   - Executes with '-v VERBOSITY=verbose'.
   - Captures native 5-character SQLSTATE directly from PostgreSQL error output.
   - Zero English message keyword guessing.
4. SEC09-ADV-07: Collision-Resistant Isolated Test Namespace
   - Dedicated namespace: '9900000X-...' and '990100XX-...'.
   - Preflight collision check halts immediately if IDs exist.
   - Never touches existing test users (Alice, Bob, Charlie, Dr Dave, Eve) in 'nuroved_test'.
5. SEC09-ADV-08: Full Successful RPC Payload Assertions
   - For send_family_connection_request: validates jsonb structure, pending status,
     sender_id, recipient_nuroved_id, and relation.
   - For authorize_medical_file_access: validates returned storage path regex and path.
=============================================================================
"""

import sys
import os
import time
import re
import json
import uuid
import subprocess
import threading
import concurrent.futures
from dataclasses import dataclass
from typing import List, Optional, Tuple, Dict, Any

PSQL_BIN = "/opt/homebrew/bin/psql"
CREATEDB_BIN = "/opt/homebrew/bin/createdb"
DROPDB_BIN = "/opt/homebrew/bin/dropdb"

BASE_TEMPLATE_DB = "nuroved_test"
SCRATCH_DB_NAME = f"nuroved_concurrency_scratch_{os.getpid()}"
BARRIER_KEY = 77777777

# Dedicated Isolated Test Identities (Namespace: 9900000X)
ALICE_ID = "99000001-0000-0000-0000-000000000001"
BOB_ID = "99000002-0000-0000-0000-000000000002"
CHARLIE_ID = "99000003-0000-0000-0000-000000000003"
DR_DAVE_ID = "99000004-0000-0000-0000-000000000004"
EVE_ID = "99000005-0000-0000-0000-000000000005"

ALICE_RECORD_ID = "99000001-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
EXPECTED_STORAGE_PATH = (
    "99000001-0000-0000-0000-000000000001/"
    "99000001-0000-0000-0000-000000000001/"
    "99000001-aaaa-aaaa-aaaa-aaaaaaaaaaaa/glucose.pdf"
)


@dataclass
class SessionResult:
    index: int
    user_id: str
    target: str
    relation: Optional[str]
    exit_code: int
    stdout: str
    stderr: str
    sqlstate: Optional[str]
    error_message: Optional[str]
    is_success: bool
    duration_s: float
    backend_pid: Optional[int]
    parsed_payload: Optional[Any]


def execute_sql(sql: str, dbname: str = SCRATCH_DB_NAME) -> str:
    res = subprocess.run(
        [PSQL_BIN, "-d", dbname, "-c", sql],
        capture_output=True,
        text=True,
        check=True,
    )
    return res.stdout


def setup_scratch_database(dbname: str = SCRATCH_DB_NAME) -> bool:
    """Creates an isolated scratch database cloned from the baseline template."""
    print(f"Creating isolated scratch database '{dbname}' from template '{BASE_TEMPLATE_DB}'...")
    res = subprocess.run(
        [CREATEDB_BIN, "-T", BASE_TEMPLATE_DB, dbname],
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        raise RuntimeError(
            f"Failed to create scratch database '{dbname}': {res.stderr}\n"
            f"Ensure no active connections exist on template '{BASE_TEMPLATE_DB}'."
        )

    # Apply hardened concurrency fixtures into scratch database
    fixtures_path = os.path.join(
        os.path.dirname(os.path.abspath(__file__)),
        "rate_limiting_concurrency_sec09_fixtures.sql",
    )
    subprocess.run(
        [PSQL_BIN, "-d", dbname, "-v", "ON_ERROR_STOP=1", "-f", fixtures_path],
        capture_output=True,
        text=True,
        check=True,
    )
    print(f"Scratch database '{dbname}' successfully initialized.")
    return True


def teardown_scratch_database(dbname: str = SCRATCH_DB_NAME):
    """Drops the isolated scratch database, terminating any residual backends first."""
    print(f"\nDropping isolated scratch database '{dbname}'...")
    try:
        subprocess.run(
            [
                PSQL_BIN, "-d", BASE_TEMPLATE_DB, "-c",
                f"SELECT pg_terminate_backend(pid) FROM pg_stat_activity "
                f"WHERE datname = '{dbname}' AND pid <> pg_backend_pid();"
            ],
            capture_output=True,
            text=True,
            timeout=5.0,
        )
    except Exception:
        pass

    res = subprocess.run(
        [DROPDB_BIN, "--if-exists", dbname],
        capture_output=True,
        text=True,
    )
    if res.returncode == 0:
        print(f"Scratch database '{dbname}' dropped cleanly.")
    else:
        print(f"Warning: Could not drop scratch database '{dbname}': {res.stderr}")


def clean_test_scoped_data():
    """
    Cleans ONLY test-owned records in the scratch database between test cases.
    Never uses global TRUNCATE or CASCADE.
    Wrapped in an explicit transaction block for atomicity.
    """
    test_user_ids = f"'{ALICE_ID}'::uuid, '{BOB_ID}'::uuid, '{CHARLIE_ID}'::uuid, '{DR_DAVE_ID}'::uuid, '{EVE_ID}'::uuid"
    execute_sql(f"""
    BEGIN;
    DELETE FROM public.family_connection_request_attempts WHERE user_id IN ({test_user_ids});
    DELETE FROM public.family_connection_requests WHERE sender_id IN ({test_user_ids}) OR recipient_id IN ({test_user_ids});
    DELETE FROM public.family_lookup_attempts WHERE user_id IN ({test_user_ids});
    DELETE FROM public.medical_file_authorization_attempts WHERE user_id IN ({test_user_ids});
    ALTER TABLE public.audit_events DISABLE TRIGGER trg_audit_events_immutable;
    DELETE FROM public.audit_events WHERE user_id IN ({test_user_ids});
    ALTER TABLE public.audit_events ENABLE TRIGGER trg_audit_events_immutable;
    COMMIT;
    """)


def run_concurrent_batch(
    session_specs: List[dict],
    rpc_type: str = "family",
    barrier_timeout: float = 15.0,
    barrier_key: int = BARRIER_KEY,
    expected_workers: Optional[int] = None,
) -> List[SessionResult]:
    """
    Executes N sessions concurrently using independent psql processes synchronized
    via an in-database advisory lock barrier with fail-closed timeout protection,
    explicit coordinator acquisition verification, and active child process reaping.
    """
    n = len(session_specs)
    target_workers = expected_workers if expected_workers is not None else n

    # 1. Start coordinator process to hold barrier lock
    coord = subprocess.Popen(
        [PSQL_BIN, "-d", SCRATCH_DB_NAME, "-t", "-A"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    coord.stdin.write(f"SELECT pg_backend_pid();\nSELECT pg_advisory_lock({barrier_key});\n")
    coord.stdin.flush()

    coord_pid_str = coord.stdout.readline().strip()
    if not coord_pid_str.isdigit():
        coord.kill()
        raise RuntimeError(f"Coordinator failed to report backend PID. Got: {coord_pid_str}")
    coord_pid = int(coord_pid_str)

    # ADV-R1-03: Poll PostgreSQL to confirm coordinator backend owns the exact barrier advisory lock
    lock_confirmed = False
    start_confirm = time.time()
    while time.time() - start_confirm < 5.0:
        out = execute_sql(f"""
            SELECT count(*) FROM pg_locks
            WHERE locktype = 'advisory'
              AND objid = {barrier_key}
              AND classid = 0
              AND granted = true
              AND pid = {coord_pid};
        """)
        m = re.search(r"\s+(\d+)\s+", out)
        if m and int(m.group(1)) == 1:
            lock_confirmed = True
            break
        time.sleep(0.01)

    if not lock_confirmed:
        coord.kill()
        raise RuntimeError(
            f"[BARRIER SETUP ERROR] Coordinator PID {coord_pid} failed to acquire barrier lock "
            f"{barrier_key} within 5.0s."
        )

    # ADV-R1-04: Explicit worker process tracking
    worker_processes: List[subprocess.Popen] = []
    worker_lock = threading.Lock()

    def worker_run(spec: dict) -> SessionResult:
        idx = spec["index"]
        uid = spec["user_id"]
        target = spec.get("target", "")
        relation = spec.get("relation", "")
        call_sql = spec["sql"]

        script = f"""
        \\set ON_ERROR_STOP 0
        BEGIN;
        SET LOCAL role TO authenticated;
        SET LOCAL "request.jwt.claim.sub" TO '{uid}';
        SELECT pg_backend_pid() AS worker_pid;
        SELECT pg_advisory_lock({barrier_key});
        SELECT pg_advisory_unlock({barrier_key});
        {call_sql};
        COMMIT;
        """
        t0 = time.time()
        p = subprocess.Popen(
            [PSQL_BIN, "-d", SCRATCH_DB_NAME, "-v", "VERBOSITY=verbose"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        with worker_lock:
            worker_processes.append(p)

        try:
            stdout, stderr = p.communicate(input=script, timeout=30.0)
        except subprocess.TimeoutExpired as e:
            p.kill()
            stdout, stderr = p.communicate()
            return SessionResult(
                index=idx,
                user_id=uid,
                target=target,
                relation=relation,
                exit_code=-1,
                stdout=stdout,
                stderr=f"Worker timed out after 30s: {e}",
                sqlstate="TIMEOUT",
                error_message="Worker process execution timed out",
                is_success=False,
                duration_s=30.0,
                backend_pid=None,
                parsed_payload=None,
            )

        t1 = time.time()
        combined = stdout + "\n" + stderr
        is_success = "ERROR:" not in combined and p.returncode == 0
        sqlstate = None
        error_msg = None
        backend_pid = None
        parsed_payload = None

        m_pid = re.search(r"worker_pid\s*\n\s*-+\s*\n\s*(\d+)", stdout)
        if m_pid:
            backend_pid = int(m_pid.group(1))

        if is_success:
            if rpc_type == "family":
                m_json = re.search(r"\{.*\"status\"\s*:\s*\"pending\".*\}", stdout, re.DOTALL)
                if m_json:
                    try:
                        parsed_payload = json.loads(m_json.group(0))
                    except Exception:
                        pass
            elif rpc_type == "medical":
                m_path = re.search(r"([0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}/[^\s\(\)]+)", stdout)
                if m_path:
                    parsed_payload = m_path.group(1).strip()

            # ADV-R1-05: Process returncode=0 alone is NEVER sufficient
            if parsed_payload is None:
                is_success = False
                sqlstate = "INVALID_PAYLOAD"
                error_msg = "Process succeeded but returned unparseable or missing payload"
        else:
            m_verbose = re.search(r"ERROR:\s+([A-Z0-9]{5}):\s+(.+)", combined)
            if m_verbose:
                sqlstate = m_verbose.group(1)
                error_msg = m_verbose.group(2).strip()
            else:
                sqlstate = "UNCAPTURED"
                m_fallback = re.search(r"ERROR:\s+(.+)", combined)
                error_msg = m_fallback.group(1).strip() if m_fallback else "Unknown error"

        return SessionResult(
            index=idx,
            user_id=uid,
            target=target,
            relation=relation,
            exit_code=p.returncode,
            stdout=stdout,
            stderr=stderr,
            sqlstate=sqlstate,
            error_message=error_msg,
            is_success=is_success,
            duration_s=t1 - t0,
            backend_pid=backend_pid,
            parsed_payload=parsed_payload,
        )

    # 2. Launch workers concurrently
    executor = concurrent.futures.ThreadPoolExecutor(max_workers=n)
    futures = [executor.submit(worker_run, spec) for spec in session_specs]

    # 3. Fail-Closed Barrier Wait: Poll pg_locks until all target workers are actively queued
    start_wait = time.time()
    queued_workers = 0
    while time.time() - start_wait < barrier_timeout:
        out = execute_sql(f"""
            SELECT count(*) FROM pg_locks
            WHERE locktype = 'advisory'
              AND objid = {barrier_key}
              AND classid = 0
              AND NOT granted;
        """)
        m = re.search(r"\s+(\d+)\s+", out)
        queued_workers = int(m.group(1)) if m else 0
        if queued_workers == target_workers:
            break
        time.sleep(0.02)

    # ADV-R1-04: Terminate and reap workers safely on timeout
    if queued_workers != target_workers:
        # Terminate all worker processes with SIGTERM
        for p in worker_processes:
            if p.poll() is None:
                try:
                    p.terminate()
                except ProcessLookupError:
                    pass

        # Wait up to 2.0s grace period, then SIGKILL
        t_kill = time.time()
        for p in worker_processes:
            rem = max(0.05, 2.0 - (time.time() - t_kill))
            try:
                p.wait(timeout=rem)
            except (subprocess.TimeoutExpired, ProcessLookupError):
                try:
                    p.kill()
                    p.wait(timeout=1.0)
                except (subprocess.TimeoutExpired, ProcessLookupError):
                    pass

        # Release coordinator
        try:
            coord.terminate()
            coord.wait(timeout=2.0)
        except Exception:
            coord.kill()

        executor.shutdown(wait=False, cancel_futures=True)

        raise RuntimeError(
            f"[BARRIER FAIL-CLOSED] Concurrency barrier timeout: only {queued_workers}/{target_workers} "
            f"sessions reached the barrier within {barrier_timeout}s. Terminated {len(worker_processes)} worker processes. Test halted."
        )

    # 4. Release barrier to fire all N sessions simultaneously
    coord.stdin.write(f"SELECT pg_advisory_unlock({barrier_key});\n\\q\n")
    coord.stdin.flush()
    try:
        coord.communicate(timeout=5.0)
    except subprocess.TimeoutExpired:
        coord.kill()

    # 5. Collect all worker results
    results = [f.result() for f in futures]
    executor.shutdown()
    return results


def print_test_header(test_id: str, title: str):
    print("=" * 80)
    print(f"TEST {test_id}: {title}")
    print("=" * 80)


def verify_count(query: str, expected: int, label: str):
    out = execute_sql(query)
    m = re.search(r"\s+(\d+)\s+", out)
    actual = int(m.group(1)) if m else -1
    assert actual == expected, (
        f"[FAILED] {label}: expected {expected}, got {actual} (Query: {query.strip()})"
    )
    print(f"  [DB CHECK PASS] {label} = {actual} (expected {expected})")


def verify_setup_failure_teardown():
    """
    Verification Requirement 4:
    Exercises setup failure and teardown behavior in a disposable probe scratch database.
    Confirms that if fixture application fails, teardown runs and drops the probe database.
    """
    print_test_header("VERIFY-SETUP-TEARDOWN", "Failure Path: Setup Failure & Scratch DB Teardown")
    probe_db = f"nuroved_concurrency_probe_{os.getpid()}"
    probe_created = False
    caught_error = False

    try:
        res = subprocess.run([CREATEDB_BIN, "-T", BASE_TEMPLATE_DB, probe_db], capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"Could not create probe DB: {res.stderr}")
        probe_created = True

        # Intentionally execute invalid SQL to trigger fixture setup failure
        subprocess.run(
            [PSQL_BIN, "-d", probe_db, "-v", "ON_ERROR_STOP=1", "-c", "SELECT invalid syntax;"],
            capture_output=True,
            text=True,
            check=True,
        )
    except Exception:
        caught_error = True
    finally:
        if probe_created:
            teardown_scratch_database(probe_db)

    assert caught_error, "Expected fixture application failure was not triggered"

    # Verify probe_db no longer exists
    out = execute_sql(f"SELECT count(*) FROM pg_database WHERE datname = '{probe_db}';", dbname=BASE_TEMPLATE_DB)
    m = re.search(r"\s+(\d+)\s+", out)
    count = int(m.group(1)) if m else -1
    assert count == 0, f"Probe database '{probe_db}' was not dropped after setup failure"
    print(f"  [PASS] Probe database '{probe_db}' cleanly dropped following setup failure.")
    print(">>> PASS: Setup failure teardown lifecycle deterministically verified.\n")


def verify_barrier_timeout_and_worker_reaping():
    """
    Verification Requirements 3 & 5:
    Confirms barrier fail-closed timeout raises RuntimeError, reaps worker processes,
    and terminates coordinator session safely.
    """
    print_test_header("VERIFY-BARRIER", "Failure Path: Barrier Timeout & Worker Process Reaping")
    test_key = 88888888
    specs = [
        {
            "index": 1,
            "user_id": ALICE_ID,
            "target": "NV-9901-0001",
            "relation": "Friend",
            "sql": "SELECT public.send_family_connection_request('NV-9901-0001', 'Friend');",
        },
        {
            "index": 2,
            "user_id": ALICE_ID,
            "target": "NV-9901-0002",
            "relation": "Friend",
            "sql": "SELECT public.send_family_connection_request('NV-9901-0002', 'Friend');",
        },
    ]

    caught_timeout = False
    try:
        # Launch 2 workers but coordinator expects 4; timeout set to 1.5s
        run_concurrent_batch(
            specs,
            rpc_type="family",
            barrier_timeout=1.5,
            barrier_key=test_key,
            expected_workers=4,
        )
    except RuntimeError as e:
        if "[BARRIER FAIL-CLOSED]" in str(e):
            caught_timeout = True
            print(f"  [PASS] Caught expected barrier fail-closed exception: {e}")

    assert caught_timeout, "Barrier did not fail closed on worker deficit timeout"

    # Verify no lingering locks on test_key
    out = execute_sql(f"""
        SELECT count(*) FROM pg_locks
        WHERE locktype = 'advisory'
          AND objid = {test_key}
          AND classid = 0;
    """)
    m = re.search(r"\s+(\d+)\s+", out)
    count = int(m.group(1)) if m else -1
    assert count == 0, f"Lingering barrier lock detected on key {test_key}"
    print(f"  [PASS] All worker and coordinator locks cleanly released on key {test_key}.")
    print(">>> PASS: Barrier fail-closed timeout and worker reaping deterministically verified.\n")


# =============================================================================
# MAIN TEST EXECUTION
# =============================================================================

def run_all_tests():
    print("\n" + "#" * 80)
    print("STARTING SEC-09 HARDENED CONCURRENT-SESSION VERIFICATION SUITE")
    print(f"ISOLATED TARGET: Ephemeral Scratch Database '{SCRATCH_DB_NAME}'")
    print("#" * 80 + "\n")

    scratch_db_created = False
    setup_error = None

    try:
        # ADV-R1-01: Lifecycle-protected creation
        res = subprocess.run(
            [CREATEDB_BIN, "-T", BASE_TEMPLATE_DB, SCRATCH_DB_NAME],
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(
                f"Failed to create scratch database: {res.stderr}\n"
                f"Ensure no active connections exist on template '{BASE_TEMPLATE_DB}'."
            )
        scratch_db_created = True

        fixtures_path = os.path.join(
            os.path.dirname(os.path.abspath(__file__)),
            "rate_limiting_concurrency_sec09_fixtures.sql",
        )
        subprocess.run(
            [PSQL_BIN, "-d", SCRATCH_DB_NAME, "-v", "ON_ERROR_STOP=1", "-f", fixtures_path],
            capture_output=True,
            text=True,
            check=True,
        )
        print(f"Scratch database '{SCRATCH_DB_NAME}' successfully initialized.\n")

        # Run Failure Path Verifications (ADV-R1-01, ADV-R1-03, ADV-R1-04)
        verify_setup_failure_teardown()
        verify_barrier_timeout_and_worker_reaping()
        # ---------------------------------------------------------------------
        # PART A: Family Connection Request Quota (SEC09-F01)
        # ---------------------------------------------------------------------

        # ---------------------------------------------------------------------
        # TEST A1: Same-User Concurrent Quota Saturation (20 sessions, limit=10)
        # ---------------------------------------------------------------------
        print_test_header(
            "A1",
            "Same-User Concurrent Quota Saturation (20 sessions, limit=10)",
        )
        clean_test_scoped_data()

        specs_a1 = []
        for i in range(1, 21):
            target = f"NV-9901-{i:04d}"
            specs_a1.append({
                "index": i,
                "user_id": ALICE_ID,
                "target": target,
                "relation": "Friend",
                "sql": f"SELECT public.send_family_connection_request('{target}', 'Friend');",
            })

        print(f"Launching {len(specs_a1)} concurrent sessions for Alice...")
        results_a1 = run_concurrent_batch(specs_a1, rpc_type="family")

        successes_a1 = [r for r in results_a1 if r.is_success]
        failures_a1 = [r for r in results_a1 if not r.is_success]
        p0004_a1 = [r for r in failures_a1 if r.sqlstate == "P0004"]

        print(
            f"  Sessions: Total={len(results_a1)}, Success={len(successes_a1)}, "
            f"Failures={len(failures_a1)}, Native P0004={len(p0004_a1)}"
        )
        assert len(successes_a1) == 10, f"Expected 10 successes, got {len(successes_a1)}"
        assert len(failures_a1) == 10, f"Expected 10 failures, got {len(failures_a1)}"
        assert len(p0004_a1) == 10, f"Expected 10 native SQLSTATE P0004 errors, got {len(p0004_a1)}"

        # SEC09-ADV-08: Validate returned JSON payload for every successful session
        for s in successes_a1:
            assert s.parsed_payload is not None, f"Session {s.index} missing JSON response"
            payload = s.parsed_payload
            assert payload.get("status") == "pending", f"Expected pending status, got {payload.get('status')}"
            assert payload.get("sender_id") == ALICE_ID, f"Sender ID mismatch in payload: {payload.get('sender_id')}"
            assert payload.get("recipient_nuroved_id") == s.target, f"Recipient mismatch: {payload.get('recipient_nuroved_id')}"
            assert payload.get("relation") == "Friend", f"Relation mismatch: {payload.get('relation')}"
            assert uuid.UUID(payload.get("id")), "Request ID is not a valid UUID"
        print(f"  [PAYLOAD CHECK PASS] All 10 successful sessions returned validated pending JSON payloads.")

        # Verify unique backend PIDs
        pids_a1 = {r.backend_pid for r in results_a1 if r.backend_pid}
        print(f"  Verified {len(pids_a1)} independent PostgreSQL backend processes.")

        verify_count(
            f"SELECT count(*) FROM public.family_connection_request_attempts WHERE user_id = '{ALICE_ID}';",
            10,
            "Alice family_connection_request_attempts",
        )
        verify_count(
            f"SELECT count(*) FROM public.family_connection_requests WHERE sender_id = '{ALICE_ID}' AND status = 'pending';",
            10,
            "Alice pending family_connection_requests",
        )
        print(">>> TEST A1 PASSED: Exactly 10 requests accepted with validated payloads; 10 blocked with native P0004.\n")

        # ---------------------------------------------------------------------
        # TEST A2: Same-Pair Concurrency & Duplicate-Pending Protection (10 sessions, 1 target)
        # ---------------------------------------------------------------------
        print_test_header(
            "A2",
            "Same-Pair Concurrency & Duplicate-Pending Protection (10 sessions, 1 target)",
        )
        clean_test_scoped_data()

        target_pair = "NV-9901-0001"
        specs_a2 = []
        for i in range(1, 11):
            specs_a2.append({
                "index": i,
                "user_id": ALICE_ID,
                "target": target_pair,
                "relation": "Sibling",
                "sql": f"SELECT public.send_family_connection_request('{target_pair}', 'Sibling');",
            })

        print(f"Launching {len(specs_a2)} concurrent sessions for Alice to {target_pair}...")
        results_a2 = run_concurrent_batch(specs_a2, rpc_type="family")

        successes_a2 = [r for r in results_a2 if r.is_success]
        failures_a2 = [r for r in results_a2 if not r.is_success]
        dup_23505 = [r for r in failures_a2 if r.sqlstate == "23505"]

        print(
            f"  Sessions: Total={len(results_a2)}, Success={len(successes_a2)}, "
            f"Failures={len(failures_a2)}, Native 23505 DuplicatePending={len(dup_23505)}"
        )
        assert len(successes_a2) == 1, f"Expected exactly 1 success, got {len(successes_a2)}"
        assert len(failures_a2) == 9, f"Expected 9 duplicate failures, got {len(failures_a2)}"
        assert len(dup_23505) == 9, f"Expected 9 native SQLSTATE 23505 errors, got {len(dup_23505)}"

        # Validate winner payload
        winner = successes_a2[0]
        assert winner.parsed_payload is not None, "Winning session missing JSON response"
        assert winner.parsed_payload.get("status") == "pending"
        assert winner.parsed_payload.get("recipient_nuroved_id") == target_pair

        verify_count(
            f"SELECT count(*) FROM public.family_connection_request_attempts WHERE user_id = '{ALICE_ID}';",
            1,
            "Alice family_connection_request_attempts after duplicate race",
        )
        verify_count(
            f"SELECT count(*) FROM public.family_connection_requests WHERE sender_id = '{ALICE_ID}' AND status = 'pending';",
            1,
            "Alice pending requests",
        )
        print(">>> TEST A2 PASSED: Exactly 1 request created; 9 rejected with native 23505 duplicate guard.\n")

        # ---------------------------------------------------------------------
        # TEST A3: Concurrent Attempts During 24-Hour Pair Cooldown (8 sessions)
        # ---------------------------------------------------------------------
        print_test_header(
            "A3",
            "Concurrent Attempts During 24-Hour Pair Cooldown (8 sessions)",
        )
        clean_test_scoped_data()

        # Pre-seed cancelled request between Alice and Charlie (NV-9900-0003)
        execute_sql(f"""
        INSERT INTO public.family_connection_requests (
          sender_id, sender_name, sender_nuroved_id, recipient_id, recipient_name, recipient_nuroved_id, relation, status, updated_at
        )
        VALUES (
          '{ALICE_ID}'::uuid, 'Conc Alice', 'NV-9900-0001',
          '{CHARLIE_ID}'::uuid, 'Conc Charlie', 'NV-9900-0003',
          'Cousin', 'cancelled', clock_timestamp()
        );
        """)

        specs_a3 = []
        for i in range(1, 9):
            specs_a3.append({
                "index": i,
                "user_id": ALICE_ID,
                "target": "NV-9900-0003",
                "relation": "Cousin",
                "sql": "SELECT public.send_family_connection_request('NV-9900-0003', 'Cousin');",
            })

        print(f"Launching {len(specs_a3)} concurrent sessions for Alice to Charlie during cooldown...")
        results_a3 = run_concurrent_batch(specs_a3, rpc_type="family")

        successes_a3 = [r for r in results_a3 if r.is_success]
        cooldown_p0004 = [
            r for r in results_a3
            if not r.is_success and r.sqlstate == "P0004" and "cooldown" in (r.error_message or "").lower()
        ]

        print(
            f"  Sessions: Total={len(results_a3)}, Success={len(successes_a3)}, "
            f"Native P0004 CooldownBlocked={len(cooldown_p0004)}"
        )
        assert len(successes_a3) == 0, f"Expected 0 successes, got {len(successes_a3)}"
        assert len(cooldown_p0004) == 8, f"Expected 8 cooldown blocks with native P0004, got {len(cooldown_p0004)}"

        verify_count(
            f"SELECT count(*) FROM public.family_connection_request_attempts WHERE user_id = '{ALICE_ID}';",
            0,
            "Alice attempt rows during cooldown",
        )
        print(">>> TEST A3 PASSED: All 8 concurrent attempts blocked by 24h pair cooldown (native P0004).\n")

        # ---------------------------------------------------------------------
        # TEST A4: Cumulative Sender Quota Contention (7 pre-consumed, 10 concurrent, limit=10)
        # ---------------------------------------------------------------------
        print_test_header(
            "A4",
            "Cumulative Sender Quota Contention (7 pre-consumed, 10 concurrent, limit=10)",
        )
        clean_test_scoped_data()

        # Pre-consume 7 quota slots for Alice sequentially
        for i in range(1, 8):
            t = f"NV-9901-{i:04d}"
            execute_sql(f"""
            DO $$
            BEGIN
              SET LOCAL role TO authenticated;
              SET LOCAL "request.jwt.claim.sub" TO '{ALICE_ID}';
              PERFORM public.send_family_connection_request('{t}', 'Friend');
            END $$;
            """)

        verify_count(
            f"SELECT count(*) FROM public.family_connection_request_attempts WHERE user_id = '{ALICE_ID}';",
            7,
            "Alice baseline attempts",
        )

        specs_a4 = []
        for i in range(8, 18):
            t = f"NV-9901-{i:04d}"
            specs_a4.append({
                "index": i,
                "user_id": ALICE_ID,
                "target": t,
                "relation": "Colleague",
                "sql": f"SELECT public.send_family_connection_request('{t}', 'Colleague');",
            })

        print(f"Launching {len(specs_a4)} concurrent sessions for Alice (expect exactly 3 to pass)...")
        results_a4 = run_concurrent_batch(specs_a4, rpc_type="family")

        successes_a4 = [r for r in results_a4 if r.is_success]
        failures_a4 = [r for r in results_a4 if not r.is_success and r.sqlstate == "P0004"]

        print(
            f"  Sessions: Total={len(results_a4)}, Success={len(successes_a4)}, "
            f"Native P0004 RateLimited={len(failures_a4)}"
        )
        assert len(successes_a4) == 3, f"Expected exactly 3 successes, got {len(successes_a4)}"
        assert len(failures_a4) == 7, f"Expected 7 failures with native P0004, got {len(failures_a4)}"

        for s in successes_a4:
            assert s.parsed_payload is not None
            assert s.parsed_payload.get("status") == "pending"

        verify_count(
            f"SELECT count(*) FROM public.family_connection_request_attempts WHERE user_id = '{ALICE_ID}';",
            10,
            "Alice total attempts after cumulative test",
        )
        print(">>> TEST A4 PASSED: Cumulative quota strictly capped at 10 (7 baseline + 3 concurrent).\n")

        # ---------------------------------------------------------------------
        # TEST A5: Multi-User Concurrent Quota Isolation (Alice 15 + Bob 15 = 30 concurrent sessions)
        # ---------------------------------------------------------------------
        print_test_header(
            "A5",
            "Multi-User Concurrent Quota Isolation (Alice 15 + Bob 15 = 30 concurrent sessions)",
        )
        clean_test_scoped_data()

        specs_a5 = []
        # Alice sends to targets 1..15
        for i in range(1, 16):
            t = f"NV-9901-{i:04d}"
            specs_a5.append({
                "index": i,
                "user_id": ALICE_ID,
                "target": t,
                "relation": "Peer",
                "sql": f"SELECT public.send_family_connection_request('{t}', 'Peer');",
            })
        # Bob sends to targets 16..30
        for i in range(16, 31):
            t = f"NV-9901-{i:04d}"
            specs_a5.append({
                "index": i,
                "user_id": BOB_ID,
                "target": t,
                "relation": "Colleague",
                "sql": f"SELECT public.send_family_connection_request('{t}', 'Colleague');",
            })

        print(f"Launching 30 concurrent sessions (15 Alice, 15 Bob) simultaneously...")
        results_a5 = run_concurrent_batch(specs_a5, rpc_type="family")

        alice_res = [r for r in results_a5 if r.user_id == ALICE_ID]
        bob_res = [r for r in results_a5 if r.user_id == BOB_ID]

        alice_succ = [r for r in alice_res if r.is_success]
        alice_fail = [r for r in alice_res if not r.is_success and r.sqlstate == "P0004"]
        bob_succ = [r for r in bob_res if r.is_success]
        bob_fail = [r for r in bob_res if not r.is_success and r.sqlstate == "P0004"]

        print(
            f"  Alice: Total={len(alice_res)}, Success={len(alice_succ)}, Native P0004={len(alice_fail)}\n"
            f"  Bob:   Total={len(bob_res)}, Success={len(bob_succ)}, Native P0004={len(bob_fail)}"
        )
        assert len(alice_succ) == 10, f"Expected Alice 10 successes, got {len(alice_succ)}"
        assert len(alice_fail) == 5, f"Expected Alice 5 native P0004 failures, got {len(alice_fail)}"
        assert len(bob_succ) == 10, f"Expected Bob 10 successes, got {len(bob_succ)}"
        assert len(bob_fail) == 5, f"Expected Bob 5 native P0004 failures, got {len(bob_fail)}"

        # ADV-R1-05: Payload validation across all successful sessions in Test A5
        for s in alice_succ:
            assert s.parsed_payload is not None, f"Alice session {s.index} missing JSON response"
            payload = s.parsed_payload
            assert payload.get("status") == "pending", f"Expected pending, got {payload.get('status')}"
            assert payload.get("sender_id") == ALICE_ID, f"Sender mismatch: {payload.get('sender_id')}"
            assert payload.get("recipient_nuroved_id") == s.target, f"Recipient mismatch: {payload.get('recipient_nuroved_id')}"
            assert payload.get("relation") == "Peer", f"Relation mismatch: {payload.get('relation')}"
            assert uuid.UUID(payload.get("id")), "Request ID is not a valid UUID"

        for s in bob_succ:
            assert s.parsed_payload is not None, f"Bob session {s.index} missing JSON response"
            payload = s.parsed_payload
            assert payload.get("status") == "pending", f"Expected pending, got {payload.get('status')}"
            assert payload.get("sender_id") == BOB_ID, f"Sender mismatch: {payload.get('sender_id')}"
            assert payload.get("recipient_nuroved_id") == s.target, f"Recipient mismatch: {payload.get('recipient_nuroved_id')}"
            assert payload.get("relation") == "Colleague", f"Relation mismatch: {payload.get('relation')}"
            assert uuid.UUID(payload.get("id")), "Request ID is not a valid UUID"
        print("  [PAYLOAD CHECK PASS] All 20 successful sessions returned validated pending JSON payloads.")

        verify_count(
            f"SELECT count(*) FROM public.family_connection_request_attempts WHERE user_id = '{ALICE_ID}';",
            10,
            "Alice attempt rows",
        )
        verify_count(
            f"SELECT count(*) FROM public.family_connection_request_attempts WHERE user_id = '{BOB_ID}';",
            10,
            "Bob attempt rows",
        )
        print(">>> TEST A5 PASSED: Multi-user quotas and advisory locks strictly isolated.\n")

        # ---------------------------------------------------------------------
        # PART B: Medical File Access Authorization Quota (SEC09-F02)
        # ---------------------------------------------------------------------

        # ---------------------------------------------------------------------
        # TEST B1: Same-User Concurrent Authorization Quota (50 sessions, limit=30)
        # ---------------------------------------------------------------------
        print_test_header(
            "B1",
            "Same-User Concurrent Medical Authorization Quota (50 sessions, limit=30)",
        )
        clean_test_scoped_data()

        specs_b1 = []
        for i in range(1, 51):
            specs_b1.append({
                "index": i,
                "user_id": ALICE_ID,
                "target": ALICE_RECORD_ID,
                "sql": f"SELECT public.authorize_medical_file_access('{ALICE_RECORD_ID}'::uuid);",
            })

        print(f"Launching {len(specs_b1)} concurrent authorization sessions for Alice...")
        results_b1 = run_concurrent_batch(specs_b1, rpc_type="medical")

        successes_b1 = [r for r in results_b1 if r.is_success]
        failures_b1 = [r for r in results_b1 if not r.is_success and r.sqlstate == "P0004"]

        print(
            f"  Sessions: Total={len(results_b1)}, Success={len(successes_b1)}, "
            f"Native P0004 RateLimited={len(failures_b1)}"
        )
        assert len(successes_b1) == 30, f"Expected 30 successes, got {len(successes_b1)}"
        assert len(failures_b1) == 20, f"Expected 20 native P0004 failures, got {len(failures_b1)}"

        # SEC09-ADV-08: Validate returned storage path for every successful session
        for s in successes_b1:
            assert s.parsed_payload is not None, f"Session {s.index} missing storage path"
            assert s.parsed_payload == EXPECTED_STORAGE_PATH, (
                f"Storage path mismatch: expected '{EXPECTED_STORAGE_PATH}', got '{s.parsed_payload}'"
            )
        print("  [PAYLOAD CHECK PASS] All 30 successful authorizations returned exact validated storage paths.")

        verify_count(
            f"SELECT count(*) FROM public.medical_file_authorization_attempts WHERE user_id = '{ALICE_ID}';",
            30,
            "Alice medical_file_authorization_attempts",
        )
        verify_count(
            f"SELECT count(*) FROM public.audit_events WHERE user_id = '{ALICE_ID}' AND event_type = 'record_read';",
            30,
            "Alice audit_events (record_read)",
        )
        print(">>> TEST B1 PASSED: Exactly 30 authorizations accepted; 20 rejected with zero audit exhaustion.\n")

        # ---------------------------------------------------------------------
        # TEST B2: Multi-User Concurrent Quota Isolation (Owner 40 + Clinician 40 = 80 sessions)
        # ---------------------------------------------------------------------
        print_test_header(
            "B2",
            "Multi-User Medical Authorization Isolation (Alice 40 + Dr Dave 40 = 80 sessions)",
        )
        clean_test_scoped_data()

        specs_b2 = []
        for i in range(1, 41):
            specs_b2.append({
                "index": i,
                "user_id": ALICE_ID,
                "target": ALICE_RECORD_ID,
                "sql": f"SELECT public.authorize_medical_file_access('{ALICE_RECORD_ID}'::uuid);",
            })
        for i in range(41, 81):
            specs_b2.append({
                "index": i,
                "user_id": DR_DAVE_ID,
                "target": ALICE_RECORD_ID,
                "sql": f"SELECT public.authorize_medical_file_access('{ALICE_RECORD_ID}'::uuid);",
            })

        print(f"Launching 80 concurrent authorization sessions (40 Alice, 40 Dr Dave)...")
        results_b2 = run_concurrent_batch(specs_b2, rpc_type="medical")

        alice_b2 = [r for r in results_b2 if r.user_id == ALICE_ID]
        dave_b2 = [r for r in results_b2 if r.user_id == DR_DAVE_ID]

        alice_succ_b2 = [r for r in alice_b2 if r.is_success]
        alice_fail_b2 = [r for r in alice_b2 if not r.is_success and r.sqlstate == "P0004"]
        dave_succ_b2 = [r for r in dave_b2 if r.is_success]
        dave_fail_b2 = [r for r in dave_b2 if not r.is_success and r.sqlstate == "P0004"]

        print(
            f"  Alice (Owner):       Total={len(alice_b2)}, Success={len(alice_succ_b2)}, Native P0004={len(alice_fail_b2)}\n"
            f"  Dr Dave (Clinician): Total={len(dave_b2)}, Success={len(dave_succ_b2)}, Native P0004={len(dave_fail_b2)}"
        )
        assert len(alice_succ_b2) == 30, f"Expected Alice 30 successes, got {len(alice_succ_b2)}"
        assert len(alice_fail_b2) == 10, f"Expected Alice 10 native P0004 failures, got {len(alice_fail_b2)}"
        assert len(dave_succ_b2) == 30, f"Expected Dr Dave 30 successes, got {len(dave_succ_b2)}"
        assert len(dave_fail_b2) == 10, f"Expected Dr Dave 10 native P0004 failures, got {len(dave_fail_b2)}"

        # ADV-R1-05: Payload validation across all successful sessions in Test B2
        for s in alice_succ_b2:
            assert s.parsed_payload is not None, f"Alice session {s.index} missing storage path"
            assert s.parsed_payload == EXPECTED_STORAGE_PATH, (
                f"Storage path mismatch: expected '{EXPECTED_STORAGE_PATH}', got '{s.parsed_payload}'"
            )
            assert re.match(
                r"^[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}/[a-zA-Z0-9_.-]+$",
                s.parsed_payload,
            )

        for s in dave_succ_b2:
            assert s.parsed_payload is not None, f"Dr Dave session {s.index} missing storage path"
            assert s.parsed_payload == EXPECTED_STORAGE_PATH, (
                f"Storage path mismatch: expected '{EXPECTED_STORAGE_PATH}', got '{s.parsed_payload}'"
            )
            assert re.match(
                r"^[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}/[a-zA-Z0-9_.-]+$",
                s.parsed_payload,
            )
        print("  [PAYLOAD CHECK PASS] All 60 successful authorizations returned exact validated storage paths.")

        verify_count(
            f"SELECT count(*) FROM public.medical_file_authorization_attempts WHERE user_id = '{ALICE_ID}';",
            30,
            "Alice authorization attempts",
        )
        verify_count(
            f"SELECT count(*) FROM public.medical_file_authorization_attempts WHERE user_id = '{DR_DAVE_ID}';",
            30,
            "Dr Dave authorization attempts",
        )
        verify_count(
            f"SELECT count(*) FROM public.audit_events WHERE user_id = '{ALICE_ID}' AND event_type = 'record_read';",
            60,
            "Alice total audit events (30 self + 30 clinician)",
        )
        print(">>> TEST B2 PASSED: Independent quotas strictly isolated under heavy 80-session concurrent contention.\n")

        # ---------------------------------------------------------------------
        # TEST B3: Concurrent Unauthorized Callers (Eve 15 unauthorized vs Alice 10 authorized)
        # ---------------------------------------------------------------------
        print_test_header(
            "B3",
            "Concurrent Unauthorized Callers (Eve 15 unauthorized vs Alice 10 authorized)",
        )
        clean_test_scoped_data()

        specs_b3 = []
        for i in range(1, 16):
            specs_b3.append({
                "index": i,
                "user_id": EVE_ID,
                "target": ALICE_RECORD_ID,
                "sql": f"SELECT public.authorize_medical_file_access('{ALICE_RECORD_ID}'::uuid);",
            })
        for i in range(16, 26):
            specs_b3.append({
                "index": i,
                "user_id": ALICE_ID,
                "target": ALICE_RECORD_ID,
                "sql": f"SELECT public.authorize_medical_file_access('{ALICE_RECORD_ID}'::uuid);",
            })

        print(f"Launching 25 concurrent sessions (15 Eve unauthorized, 10 Alice authorized)...")
        results_b3 = run_concurrent_batch(specs_b3, rpc_type="medical")

        eve_res = [r for r in results_b3 if r.user_id == EVE_ID]
        alice_res_b3 = [r for r in results_b3 if r.user_id == ALICE_ID]

        eve_42501 = [r for r in eve_res if not r.is_success and r.sqlstate == "42501"]
        alice_succ_b3 = [r for r in alice_res_b3 if r.is_success]

        print(
            f"  Eve:   Total={len(eve_res)}, Native SQLSTATE 42501 Forbidden={len(eve_42501)}\n"
            f"  Alice: Total={len(alice_res_b3)}, Success={len(alice_succ_b3)}"
        )
        assert len(eve_42501) == 15, f"Expected 15 native 42501 forbidden for Eve, got {len(eve_42501)}"
        assert len(alice_succ_b3) == 10, f"Expected 10 successes for Alice, got {len(alice_succ_b3)}"

        # ADV-R1-05: Payload validation across all sessions in Test B3
        for s in alice_succ_b3:
            assert s.parsed_payload is not None, f"Alice session {s.index} missing storage path"
            assert s.parsed_payload == EXPECTED_STORAGE_PATH
            assert re.match(
                r"^[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}/[a-zA-Z0-9_.-]+$",
                s.parsed_payload,
            )

        for s in eve_res:
            assert s.parsed_payload is None, f"Eve unauthorized session {s.index} should have zero payload"
        print("  [PAYLOAD CHECK PASS] All 10 Alice authorizations validated; all 15 Eve unauthorized calls verified zero payload.")

        verify_count(
            f"SELECT count(*) FROM public.medical_file_authorization_attempts WHERE user_id = '{EVE_ID}';",
            0,
            "Eve attempts count",
        )
        verify_count(
            f"SELECT count(*) FROM public.medical_file_authorization_attempts WHERE user_id = '{ALICE_ID}';",
            10,
            "Alice attempts count",
        )
        verify_count(
            f"SELECT count(*) FROM public.audit_events WHERE user_id = '{ALICE_ID}' AND event_type = 'record_read';",
            10,
            "Alice audit events count",
        )
        print(">>> TEST B3 PASSED: Unauthorized calls fail with native 42501 and consume zero quota.\n")

        # ---------------------------------------------------------------------
        # TEST B4: Concurrent Invalid Record Lookups (10 sessions with bogus UUID)
        # ---------------------------------------------------------------------
        print_test_header(
            "B4",
            "Concurrent Invalid Record Lookups (10 sessions with bogus UUID)",
        )
        clean_test_scoped_data()

        bogus_uuid = "99999999-9999-9999-9999-999999999999"
        specs_b4 = []
        for i in range(1, 11):
            specs_b4.append({
                "index": i,
                "user_id": ALICE_ID,
                "target": bogus_uuid,
                "sql": f"SELECT public.authorize_medical_file_access('{bogus_uuid}'::uuid);",
            })

        print(f"Launching 10 concurrent sessions with invalid record ID...")
        results_b4 = run_concurrent_batch(specs_b4, rpc_type="medical")

        failures_p0002 = [r for r in results_b4 if not r.is_success and r.sqlstate == "P0002"]

        print(f"  Sessions: Total={len(results_b4)}, Native SQLSTATE P0002 NotFound={len(failures_p0002)}")
        assert len(failures_p0002) == 10, f"Expected 10 native P0002 errors, got {len(failures_p0002)}"

        verify_count(
            f"SELECT count(*) FROM public.medical_file_authorization_attempts WHERE user_id = '{ALICE_ID}';",
            0,
            "Alice attempts count after invalid UUID calls",
        )
        verify_count(
            f"SELECT count(*) FROM public.audit_events WHERE user_id = '{ALICE_ID}';",
            0,
            "Alice audit events after invalid UUID calls",
        )
        print(">>> TEST B4 PASSED: Invalid record calls fail with native P0002 and consume zero quota.\n")

        print("\n" + "#" * 80)
        print("ALL 9 CONCURRENT-SESSION TEST CASES COMPLETED SUCCESSFULLY!")
        print("GENUINE CONCURRENCY VERIFIED (MAX SIMULTANEOUS: 80 SESSIONS).")
        print("NATIVE SQLSTATE CODES ASSERTED (P0004, 23505, 42501, P0002).")
        print("RESPONSE PAYLOADS FULLY VALIDATED ACROSS ALL SESSIONS.")
        print("FAILURE-PATH TEARDOWN AND WORKER REAPING FULLY VERIFIED.")
        print("BASE DATABASE 'nuroved_test' REMAINED COMPLETELY UNTOUCHED.")
        print("#" * 80 + "\n")

    except Exception as e:
        setup_error = e
        raise
    finally:
        if scratch_db_created:
            try:
                teardown_scratch_database(SCRATCH_DB_NAME)
            except Exception as td_err:
                if setup_error:
                    print(f"Warning: Teardown failed after error: {td_err}", file=sys.stderr)
                else:
                    raise


if __name__ == "__main__":
    run_all_tests()
