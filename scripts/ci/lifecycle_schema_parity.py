#!/usr/bin/env python3
"""Check lifecycle registry record names and newly registered fields vs schema."""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys


NEW_RECORD_FIELDS: dict[str, dict[str, str]] = {
    "AccountabilityPodRecord": {
        "creatorID": "STRING",
        "dateCreated": "STRING",
        "dateUpdated": "STRING",
        "id": "STRING",
        "inviteCode": "STRING",
        "members": "LIST<STRING>",
        "name": "STRING",
        "weeklyGoal": "STRING",
    },
    "AcceptedSubstitution": {
        "accepted": "INT64",
        "date": "STRING",
        "originalExercise": "STRING",
        "reason": "STRING",
        "substituteExercise": "STRING",
    },
    "CoachPlanFeedback": {
        "copySource": "STRING",
        "dateCreated": "STRING",
        "id": "STRING",
        "promptVersion": "STRING",
        "ratingRaw": "STRING",
        "reasonCodesJSON": "STRING",
        "surface": "STRING",
        "workoutID": "STRING",
    },
    "CoachWeeklySummary": {
        "generatedAt": "STRING",
        "muscleGroupsHit": "LIST<STRING>",
        "observations": "LIST<STRING>",
        "recommendations": "LIST<STRING>",
        "totalMinutes": "INT64",
        "weekStartDate": "STRING",
        "workoutsCompleted": "INT64",
    },
    "GrowthEvent": {
        "dateCreated": "STRING",
        "id": "STRING",
        "name": "STRING",
        "propertiesJSON": "STRING",
        "source": "STRING",
    },
    "ProgramSessionRecord": {
        "id": "STRING",
        "programId": "STRING",
        "sessionId": "STRING",
        "week": "INT64",
        "workoutId": "STRING",
    },
    "PodEncouragementRecord": {
        "dateCreated": "STRING",
        "id": "STRING",
        "nudgeTypeRaw": "STRING",
        "podID": "STRING",
        "recipientID": "STRING",
        "senderID": "STRING",
        "senderName": "STRING",
    },
    "WorkoutCompletionCheckIn": {
        "dateCreated": "STRING",
        "id": "STRING",
        "pain": "INT64",
        "sessionRPE": "INT64",
        "soreness": "INT64",
        "wasRightForToday": "INT64",
        "workoutID": "STRING",
    },
    "WorkoutCompletionMemory": {
        "dateCreated": "STRING",
        "energyLevel": "STRING",
        "exerciseNames": "LIST<STRING>",
        "id": "STRING",
        "painRelatedSwaps": "LIST<STRING>",
        "personalRecords": "LIST<STRING>",
        "skippedOrChangedExercises": "LIST<STRING>",
        "substitutionsAccepted": "LIST<STRING>",
        "workoutID": "STRING",
    },
    "WorkoutEdit": {
        "date": "STRING",
        "editType": "STRING",
        "exerciseName": "STRING",
        "replacementExercise": "STRING",
    },
}


def _record_type_constants(source_root: Path) -> dict[str, str]:
    constants: dict[str, str] = {}
    declaration = re.compile(
        r"\b(?:struct|class|enum|actor)\s+([A-Za-z_]\w*)[^{]*\{"
    )
    property_pattern = re.compile(
        r"\bstatic\s+let\s+recordType\s*=\s*\"([^\"]+)\""
    )

    for path in source_root.rglob("*.swift"):
        text = path.read_text()
        declarations = list(declaration.finditer(text))
        for property_match in property_pattern.finditer(text):
            owners = [match for match in declarations if match.start() < property_match.start()]
            if not owners:
                continue
            constants[f"{owners[-1].group(1)}.recordType"] = property_match.group(1)
    return constants


def _registry_types(registry_text: str, source_root: Path) -> tuple[set[str], set[str], set[str]]:
    constants = _record_type_constants(source_root)
    call_pattern = re.compile(
        r"\btyped\(\s*\"[^\"]+\"\s*,\s*\"[^\"]+\"\s*,\s*"
        r"(\"(?:[^\"\\]|\\.)*\"|[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)",
        re.DOTALL,
    )
    canonical: list[str] = []
    for match in call_pattern.finditer(registry_text):
        value = match.group(1)
        if value.startswith('"'):
            canonical.append(value[1:-1])
        elif value in constants:
            canonical.append(constants[value])
        else:
            canonical.append(f"<unresolved:{value}>")

    aliases: set[str] = set()
    alias_pattern = re.compile(
        r"RecordLifecycleAlias\(\s*storageName:\s*\"([^\"]+)\"\s*,"
        r"\s*surface:\s*\.(guestLocal|cloudKit)",
        re.DOTALL,
    )
    for match in alias_pattern.finditer(registry_text):
        if match.group(2) == "cloudKit":
            aliases.add(match.group(1))

    non_user_start = registry_text.find("public static let nonUserCloudKitTypes")
    non_user_end = registry_text.find("public static var migrationDescriptors", non_user_start)
    non_user_text = registry_text[non_user_start:non_user_end]
    non_user = set(re.findall(r'^\s*\"([^\"]+)\"\s*:', non_user_text, re.MULTILINE))
    return set(canonical), aliases, non_user


def _schema_records(schema_text: str) -> dict[str, tuple[dict[str, str], str]]:
    records: dict[str, tuple[dict[str, str], str]] = {}
    record_pattern = re.compile(
        r"^\s*RECORD TYPE\s+([A-Za-z_]\w*)\s*\((.*?)^\s*\);",
        re.MULTILINE | re.DOTALL,
    )
    field_pattern = re.compile(
        r"^\s*([A-Za-z_]\w*)\s+(LIST<[^>]+>|STRING|INT64|DOUBLE|TIMESTAMP|REFERENCE)(?=[\s,]|$)"
    )
    for match in record_pattern.finditer(schema_text):
        name, body = match.groups()
        fields: dict[str, str] = {}
        for line in body.splitlines():
            field = field_pattern.match(line)
            if field and not field.group(1).startswith("___"):
                fields[field.group(1)] = field.group(2)
        records[name] = (fields, body)
    return records


def audit(root: Path, schema_path: Path | None = None) -> list[str]:
    registry_path = root / "SundeeFundee/Sources/SundeeFundeeKit/DataLayer/RecordLifecycleRegistry.swift"
    source_root = root / "SundeeFundee/Sources/SundeeFundeeKit"
    schema_path = schema_path or root / "SundeeFundeeApp/cloudkit-schema.json"
    registry_text = registry_path.read_text()
    schema_text = schema_path.read_text()
    canonical, aliases, non_user = _registry_types(registry_text, source_root)
    records = _schema_records(schema_text)
    schema_types = set(records)
    registered = canonical | aliases
    errors: list[str] = []

    unresolved = sorted(name for name in canonical if name.startswith("<unresolved:"))
    if unresolved:
        errors.append("Lifecycle registry recordType constants could not be resolved: " + ", ".join(unresolved))

    missing = sorted(canonical - schema_types)
    if missing:
        errors.append("Lifecycle registry record types missing from CloudKit schema: " + ", ".join(missing))

    unregistered = sorted(schema_types - registered - non_user)
    if unregistered:
        errors.append("CloudKit schema types have no lifecycle or non-user classification: " + ", ".join(unregistered))

    for record_type in sorted(registered & schema_types):
        _, body = records[record_type]
        if not re.search(r'\"___recordID\"\s+REFERENCE QUERYABLE\b', body):
            errors.append(f"{record_type} is missing a queryable CloudKit record ID index")

    for record_type, expected_fields in NEW_RECORD_FIELDS.items():
        if record_type not in records:
            continue
        actual_fields, _ = records[record_type]
        if actual_fields != expected_fields:
            errors.append(
                f"{record_type} application fields do not match the lifecycle model "
                f"(expected {expected_fields}; found {actual_fields})"
            )

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--schema", type=Path)
    args = parser.parse_args()
    errors = audit(args.root, args.schema)
    if errors:
        print("Lifecycle/schema parity failed:")
        for error in errors:
            print(f"- {error}")
        return 1
    print("Lifecycle registry and CloudKit schema are in parity.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
