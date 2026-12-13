#!/usr/bin/env python3
"""Deterministic SQL schema, privacy allowlist, and migration integrity gates.

Runs in CI / contracts (<0.1s, zero PostgreSQL required) to catch schema drift
before remote Postgres CI:
1. All managed_tables allowlists (schema.sql fresh guard, schema.sql privacy
   boundary, backend-data-privacy.sql) stay identical and duplicate-free.
2. Every CREATE TABLE across backend/sql/*.sql and non-test backend/src/*.ts is
   covered by managed_tables.
3. Every managed_tables entry is materialized by backend/sql/schema.sql, loaded
   in backendDataPrivacy.test.ts optionalSQL, or explicitly retired (prevents
   42P01 failures that previously surfaced only in Postgres CI).
4. Additive SQL migrations in backend/sql/*.sql never redeclare a schema.sql
   table with columns missing from schema.sql.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PRIVACY_MARKER = "-- Backend-owned table privacy boundary"

CREATE_TABLE_RE = re.compile(
    r"\bcreate\s+table\s+(?:if\s+not\s+exists\s+)?([a-zA-Z_][a-zA-Z0-9_]*)",
    re.IGNORECASE,
)
CREATE_TABLE_BLOCK_RE = re.compile(
    r"\bcreate\s+table\s+(?:if\s+not\s+exists\s+)?([a-zA-Z_][a-zA-Z0-9_]*)\s*\(([\s\S]*?)\n\);",
    re.IGNORECASE,
)
ALTER_ADD_COLUMN_RE = re.compile(
    r"\balter\s+table\s+(?:if\s+exists\s+)?([a-zA-Z_][a-zA-Z0-9_]*)\s+add\s+column\s+(?:if\s+not\s+exists\s+)?([a-zA-Z_][a-zA-Z0-9_]*)\b",
    re.IGNORECASE,
)
MANAGED_TABLES_ARRAY_RE = re.compile(
    r"managed_tables\s+text\[\]\s*:=\s*array\[([\s\S]*?)\]",
    re.IGNORECASE,
)


def strip_sql_comments(sql: str) -> str:
    """Remove -- line comments and /* ... */ block comments from SQL text."""
    without_block = re.sub(r"/\*[\s\S]*?\*/", "", sql)
    return re.sub(r"--[^\n]*", "", without_block)


def extract_table_names(text: str, *, strip_comments: bool = True) -> set[str]:
    cleaned = strip_sql_comments(text) if strip_comments else text
    return {m.group(1).lower() for m in CREATE_TABLE_RE.finditer(cleaned)}


def extract_managed_tables_blocks(sql: str) -> list[list[str]]:
    blocks: list[list[str]] = []
    for match in MANAGED_TABLES_ARRAY_RE.finditer(sql):
        blocks.append([m.group(1).lower() for m in re.finditer(r"'([a-z0-9_]+)'", match.group(1), re.IGNORECASE)])
    return blocks


def extract_table_columns(sql: str, *, include_alters: bool = True) -> dict[str, set[str]]:
    """Extract {table_name: {col_name, ...}} from CREATE TABLE (and optionally ALTER TABLE ADD COLUMN)."""
    tables: dict[str, set[str]] = {}
    for match in CREATE_TABLE_BLOCK_RE.finditer(sql):
        table = match.group(1).lower()
        cols = tables.setdefault(table, set())
        for raw_line in match.group(2).splitlines():
            line = re.sub(r"--.*$", "", raw_line).strip()
            if not line or re.match(r"^(?:constraint|primary|unique|foreign|check)\b", line, re.IGNORECASE):
                continue
            col_match = re.match(r"^([a-z_][a-z0-9_]*)\s+", line, re.IGNORECASE)
            if col_match:
                cols.add(col_match.group(1).lower())
    if include_alters:
        for match in ALTER_ADD_COLUMN_RE.finditer(strip_sql_comments(sql)):
            tables.setdefault(match.group(1).lower(), set()).add(match.group(2).lower())
    return tables


def extract_retired_legacy_tables(privacy_test_ts: str) -> set[str]:
    match = re.search(
        r"const\s+retiredLegacyTables\s*=\s*\[([\s\S]*?)\]\s*as\s+const",
        privacy_test_ts,
    )
    if not match:
        raise ValueError("retiredLegacyTables constant not found in backendDataPrivacy.test.ts")
    return {m.group(1).lower() for m in re.finditer(r'"([a-z0-9_]+)"', match.group(1), re.IGNORECASE)}


def extract_optional_sql_relative_paths(privacy_test_ts: str) -> list[str]:
    match = re.search(r"const\s+optionalSQL\s*=\s*\[([\s\S]*?)\];", privacy_test_ts)
    if not match:
        raise ValueError("optionalSQL array not found in backendDataPrivacy.test.ts")
    return re.findall(r'new\s+URL\(\s*"([^"]+\.sql)"', match.group(1))


def find_allowlist_and_materialization_violations(
    schema_sql: str,
    privacy_sql: str,
    source_tables: set[str],
    optional_sql_tables: set[str],
    retired_tables: set[str],
) -> list[str]:
    """Validate 3-way managed_tables parity, source coverage, and PG-CI 42P01 materialization."""
    violations: list[str] = []

    if PRIVACY_MARKER not in schema_sql:
        return [f"backend/sql/schema.sql missing privacy boundary marker `{PRIVACY_MARKER}`"]
    if PRIVACY_MARKER not in privacy_sql:
        return [f"backend/sql/backend-data-privacy.sql missing privacy boundary marker `{PRIVACY_MARKER}`"]

    schema_prefix, schema_suffix = schema_sql.split(PRIVACY_MARKER, 1)
    _, privacy_suffix = privacy_sql.split(PRIVACY_MARKER, 1)

    if schema_suffix != privacy_suffix:
        violations.append(
            "Privacy boundary block after `-- Backend-owned table privacy boundary` diverged "
            "between backend/sql/schema.sql and backend/sql/backend-data-privacy.sql"
        )

    guard_blocks = extract_managed_tables_blocks(schema_prefix)
    schema_privacy_blocks = extract_managed_tables_blocks(schema_suffix)
    upgrade_privacy_blocks = extract_managed_tables_blocks(privacy_sql)

    if len(guard_blocks) != 1:
        violations.append(f"Expected 1 fresh-schema guard managed_tables array in schema.sql, found {len(guard_blocks)}")
    if len(schema_privacy_blocks) != 1:
        violations.append(f"Expected 1 post-DDL managed_tables array in schema.sql, found {len(schema_privacy_blocks)}")
    if len(upgrade_privacy_blocks) != 1:
        violations.append(
            f"Expected 1 managed_tables array in backend-data-privacy.sql, found {len(upgrade_privacy_blocks)}"
        )
    if violations:
        return violations

    named_blocks = (
        ("schema.sql (fresh-schema guard)", guard_blocks[0]),
        ("schema.sql (privacy boundary)", schema_privacy_blocks[0]),
        ("backend-data-privacy.sql", upgrade_privacy_blocks[0]),
    )
    for label, entries in named_blocks:
        seen: set[str] = set()
        dupes = sorted({t for t in entries if t in seen or seen.add(t)})
        if dupes:
            violations.append(f"{label} has duplicate managed_tables entries: {dupes}")

    guard_set = set(guard_blocks[0])
    schema_priv_set = set(schema_privacy_blocks[0])
    upgrade_priv_set = set(upgrade_privacy_blocks[0])

    if guard_set != schema_priv_set:
        violations.append(
            f"schema.sql fresh-schema guard vs privacy boundary managed_tables drift: "
            f"only_in_guard={sorted(guard_set - schema_priv_set)}, "
            f"only_in_boundary={sorted(schema_priv_set - guard_set)}"
        )
    if schema_priv_set != upgrade_priv_set:
        violations.append(
            f"schema.sql vs backend-data-privacy.sql managed_tables drift: "
            f"only_in_schema={sorted(schema_priv_set - upgrade_priv_set)}, "
            f"only_in_privacy={sorted(upgrade_priv_set - schema_priv_set)}"
        )

    managed = guard_set | schema_priv_set | upgrade_priv_set
    untracked_tables = sorted(source_tables - managed)
    if untracked_tables:
        violations.append(
            f"CREATE TABLE entries missing from managed_tables privacy allowlists: {untracked_tables}"
        )

    core_tables = extract_table_names(schema_sql)
    materialized = core_tables | optional_sql_tables | retired_tables
    ghost_tables = sorted(managed - materialized)
    if ghost_tables:
        violations.append(
            "managed_tables contains table(s) not created by backend/sql/schema.sql, not loaded in "
            "backendDataPrivacy.test.ts optionalSQL, and not in retiredLegacyTables — will fail "
            f"Postgres CI with 42P01: {ghost_tables}. Add CREATE TABLE to backend/sql/schema.sql "
            "or wire the additive SQL file into optionalSQL."
        )

    return violations


def find_additive_schema_collision_violations(
    schema_sql: str,
    additive_sql_by_name: dict[str, str],
) -> list[str]:
    """Ensure no additive SQL migration redeclares a schema.sql table via CREATE TABLE with incompatible columns."""
    schema_cols = extract_table_columns(schema_sql, include_alters=True)
    violations: list[str] = []
    for name, sql in sorted(additive_sql_by_name.items()):
        additive_cols = extract_table_columns(sql, include_alters=False)
        for table, cols in sorted(additive_cols.items()):
            if table not in schema_cols:
                continue
            missing = sorted(cols - schema_cols[table])
            if missing:
                violations.append(
                    f"backend/sql/{name} redeclares table `{table}` with column(s) missing from "
                    f"backend/sql/schema.sql: {missing}"
                )
    return violations


class SqlSchemaContractTests(unittest.TestCase):
    def test_live_sql_managed_tables_and_pg_materialization_parity(self):
        schema_sql = (ROOT / "backend/sql/schema.sql").read_text(encoding="utf-8")
        privacy_sql = (ROOT / "backend/sql/backend-data-privacy.sql").read_text(encoding="utf-8")
        privacy_test = (ROOT / "backend/src/backendDataPrivacy.test.ts").read_text(encoding="utf-8")

        source_tables: set[str] = set()
        for path in sorted((ROOT / "backend/sql").glob("*.sql")):
            source_tables |= extract_table_names(path.read_text(encoding="utf-8"))
        for path in sorted((ROOT / "backend/src").rglob("*.ts")):
            if path.name.endswith(".test.ts"):
                continue
            source_tables |= extract_table_names(path.read_text(encoding="utf-8"), strip_comments=False)

        optional_tables: set[str] = set()
        for rel in extract_optional_sql_relative_paths(privacy_test):
            sql_path = (ROOT / "backend/src" / rel).resolve()
            self.assertTrue(sql_path.exists(), f"optionalSQL references missing file: {rel}")
            optional_tables |= extract_table_names(sql_path.read_text(encoding="utf-8"))

        retired = extract_retired_legacy_tables(privacy_test)
        violations = find_allowlist_and_materialization_violations(
            schema_sql=schema_sql,
            privacy_sql=privacy_sql,
            source_tables=source_tables,
            optional_sql_tables=optional_tables,
            retired_tables=retired,
        )
        self.assertEqual(violations, [], "\n".join(violations))

    def test_live_additive_migrations_do_not_collide_with_schema_sql(self):
        schema_sql = (ROOT / "backend/sql/schema.sql").read_text(encoding="utf-8")
        additive = {
            path.name: path.read_text(encoding="utf-8")
            for path in sorted((ROOT / "backend/sql").glob("*.sql"))
            if path.name != "schema.sql"
        }
        violations = find_additive_schema_collision_violations(schema_sql, additive)
        self.assertEqual(violations, [], "\n".join(violations))

    def test_negative_proof_catches_42p01_ghost_table_allowlist_drift_and_column_collision(self):
        minimal_schema = (
            "do $guard$ declare managed_tables text[] := array['places', 'ghost_cache']; begin end $guard$;\n"
            "create table if not exists places (\n"
            "  id text primary key,\n"
            "  name text not null\n"
            ");\n"
            f"{PRIVACY_MARKER}\n"
            "do $priv$ declare managed_tables text[] := array['places', 'ghost_cache']; begin end $priv$;\n"
        )
        minimal_privacy = (
            f"{PRIVACY_MARKER}\n"
            "do $priv$ declare managed_tables text[] := array['places', 'ghost_cache']; begin end $priv$;\n"
        )
        ghost_hits = find_allowlist_and_materialization_violations(
            schema_sql=minimal_schema,
            privacy_sql=minimal_privacy,
            source_tables={"places", "ghost_cache"},
            optional_sql_tables=set(),
            retired_tables=set(),
        )
        self.assertTrue(
            any("42P01" in msg and "ghost_cache" in msg for msg in ghost_hits),
            f"Expected 42P01 ghost_cache violation, got: {ghost_hits}",
        )

        collision_hits = find_additive_schema_collision_violations(
            minimal_schema,
            {
                "bad-additive.sql": (
                    "create table if not exists places (\n"
                    "  id text primary key,\n"
                    "  extra_unreconciled_col text\n"
                    ");\n"
                )
            },
        )
        self.assertEqual(len(collision_hits), 1)
        self.assertIn("extra_unreconciled_col", collision_hits[0])


if __name__ == "__main__":
    unittest.main()
