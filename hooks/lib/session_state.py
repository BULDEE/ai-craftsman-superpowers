#!/usr/bin/env python3
"""
Shared session-state management for craftsman hooks.

Provides atomic read/write operations for session-state.json,
eliminating duplication across hook scripts.

Usage from bash hooks:
    python3 "$ROOT_DIR/hooks/lib/session_state.py" <command> [args...]

Commands:
    read <state_path> <key> [default]                              - Read a key from session state
    read-json <state_path>                                         - Dump full state as JSON
    write <state_path> <json_data>                                 - Atomically write full state
    merge <state_path> <key> <json_value>                          - Atomically merge a key into state
    append <state_path> <list_key> <json_item> [max_entries]       - Atomically append to list
    increment <state_path> <counter_key>                           - Atomically increment a counter
    check-flag <state_path> <key>                                  - Print 'true'/'false' for boolean key
    record-violation <state_path> <file> <directory> <rules_json> [--detect] [--keep] [--landed] [--agent=<id>]
                                                                   - Replace the file's pending verdicts (an
                                                                     empty list clears them) and track patterns;
                                                                     --detect also prints the cross-file patterns,
                                                                     --keep adds a refusal to what the file owes,
                                                                     --landed also replaces what is on disk,
                                                                     --advisory=<json> replaces the advisory findings
    detect-patterns <state_path>                                   - Detect cross-file patterns
    pre-compact <state_path>                                       - Print the compaction summary instructions for open items,
                                                                     and forget the advisory findings said
    get-previous-violations <state_path> <file> [--with-advisory]  - Get previously blocked rules for a file,
                                                                     and on a second line its advisory ones
    read-session-metrics <state_path>                              - Read the subagent count and the agent types
    take-unseen-techniques <state_path> <rule>...                  - Print the rules whose technique this session
                                                                     has not shown, and record them as shown
    take-advisory-news <state_path> <file> <rule>=<count>...       - Print the file's advisory rules this session
                                                                     has not said at that count, and record them
    set-verified                                                   - Set verified=true (auto-resolves path via bridge file)
"""

import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import runtime_paths

CROSS_FILE_PATTERN_THRESHOLD = 3
DIRECTORY_PATTERN_THRESHOLD = 2


def read_state(state_path: str) -> dict:
    try:
        with open(state_path) as state_file:
            return json.load(state_file)
    except (FileNotFoundError, json.JSONDecodeError):
        return {}


def write_state_atomically(state_path: str, state: dict) -> None:
    parent_directory = os.path.dirname(state_path)
    os.makedirs(parent_directory, exist_ok=True)
    file_descriptor, temporary_path = tempfile.mkstemp(dir=parent_directory, suffix='.tmp')
    try:
        with os.fdopen(file_descriptor, 'w') as temporary_file:
            json.dump(state, temporary_file)
        os.rename(temporary_path, state_path)
    except Exception:
        try:
            os.unlink(temporary_path)
        except OSError:
            pass
        raise


def _track_violation_patterns(patterns: dict, violated_rules: list, directory: str, file_path: str) -> None:
    for rule_identifier in violated_rules:
        directory_grouping = patterns.setdefault(rule_identifier, {})
        files_in_directory = directory_grouping.setdefault(directory, [])
        if file_path not in files_in_directory:
            files_in_directory.append(file_path)


def _find_cross_file_patterns(violation_patterns: dict) -> list[str]:
    detected_patterns = []

    for rule_identifier, directory_mapping in violation_patterns.items():
        unique_files = set()
        for files_in_directory in directory_mapping.values():
            unique_files.update(files_in_directory)

        if len(unique_files) >= CROSS_FILE_PATTERN_THRESHOLD:
            detected_patterns.append(
                f'PATTERN:{rule_identifier}:{len(unique_files)} files'
            )

        for directory, files_in_directory in directory_mapping.items():
            is_meaningful_directory = directory not in ('', '.')
            if len(files_in_directory) >= DIRECTORY_PATTERN_THRESHOLD and is_meaningful_directory:
                detected_patterns.append(
                    f'DIR_PATTERN:{rule_identifier}:{directory}:{len(files_in_directory)} files'
                )

    return detected_patterns


# -- CLI Command Handlers --

def handle_read(arguments: list[str]) -> None:
    state_path, key = arguments[0], arguments[1]
    default_value = arguments[2] if len(arguments) > 2 else ''
    state = read_state(state_path)
    value = state.get(key, default_value)
    if isinstance(value, (dict, list)):
        print(json.dumps(value))
    else:
        print(value)


def handle_read_json(arguments: list[str]) -> None:
    state = read_state(arguments[0])
    json.dump(state, sys.stdout)


# The pre-write gate held a finding back because the file already held it on
# disk (CR-306). The next post-write of that file takes the counts once, so the
# two hooks agree on what blocks and a stale count never outlives one write.
def handle_hold(arguments: list[str]) -> None:
    state_path, file_key, counts = arguments[0], arguments[1], json.loads(arguments[2])
    state = read_state(state_path)
    state.setdefault('held_findings', {})[file_key] = counts
    write_state_atomically(state_path, state)


def handle_take_held(arguments: list[str]) -> None:
    state_path, file_key = arguments[0], arguments[1]
    state = read_state(state_path)
    counts = state.get('held_findings', {}).pop(file_key, None)
    if counts is None:
        return
    write_state_atomically(state_path, state)
    for rule, count in counts.items():
        print(f"{rule}\t{count}")


# The rules whose technique this session has not shown yet, in argument order,
# recorded as shown on the way out (CR-436): a finding carries its technique on
# the first fire of the rule in a session, and the rule alone afterwards.
def handle_take_unseen_techniques(arguments: list[str]) -> None:
    state_path, rules = arguments[0], arguments[1:]
    state = read_state(state_path)
    shown = state.get('techniques_shown', [])
    unseen = [rule for rule in dict.fromkeys(rules) if rule not in shown]
    if not unseen:
        return
    state['techniques_shown'] = shown + unseen
    write_state_atomically(state_path, state)
    for rule in unseen:
        print(rule)


# The advisory rules of a file that are news to this session, in argument
# order, each given as <rule>=<count> (CR-471): a rule never said on the file,
# or one the file now holds more findings of than when it was last said. What
# is printed is recorded as said with its count, and a count that dropped
# keeps the higher one, so a finding fixed and put back is not news.
def _parse_rule_counts(pairs: list[str]) -> dict:
    return {rule: int(count) for rule, count in (pair.rsplit('=', 1) for pair in pairs)}


def handle_take_advisory_news(arguments: list[str]) -> None:
    state_path, file_key, counts = arguments[0], arguments[1], _parse_rule_counts(arguments[2:])
    state = read_state(state_path)
    said = state.setdefault('advisory_said', {}).setdefault(file_key, {})
    news = [rule for rule, count in counts.items() if count > said.get(rule, 0)]
    if not news:
        return
    said.update({rule: counts[rule] for rule in news})
    write_state_atomically(state_path, state)
    print('\n'.join(news))


def handle_write(arguments: list[str]) -> None:
    state_path, data = arguments[0], json.loads(arguments[1])
    write_state_atomically(state_path, data)


def handle_merge(arguments: list[str]) -> None:
    state_path, key, value = arguments[0], arguments[1], json.loads(arguments[2])
    state = read_state(state_path)
    state[key] = value
    write_state_atomically(state_path, state)


def handle_append(arguments: list[str]) -> None:
    state_path, list_key, item = arguments[0], arguments[1], json.loads(arguments[2])
    max_entries = int(arguments[3]) if len(arguments) > 3 else None
    state = read_state(state_path)
    entries = state.setdefault(list_key, [])
    entries.append(item)
    if max_entries and len(entries) > max_entries:
        entries[:] = entries[-max_entries:]
    write_state_atomically(state_path, state)


def handle_list_upsert(arguments: list[str]) -> None:
    """list-upsert <file> <list_key> <field> <item json> [max]: replace the entry
    whose <field> equals the item's, else append; the list is capped at max."""
    state_path, list_key, field, item = arguments[0], arguments[1], arguments[2], json.loads(arguments[3])
    max_entries = int(arguments[4]) if len(arguments) > 4 else None
    state = read_state(state_path)
    entries = state.setdefault(list_key, [])
    entries[:] = [entry for entry in entries if not (isinstance(entry, dict) and entry.get(field) == item.get(field))]
    entries.append(item)
    if max_entries and len(entries) > max_entries:
        entries[:] = entries[-max_entries:]
    write_state_atomically(state_path, state)


def handle_list_remove(arguments: list[str]) -> None:
    """list-remove <file> <list_key> <field> <value>: drop every entry whose <field> equals <value>."""
    state_path, list_key, field, value = arguments[0], arguments[1], arguments[2], arguments[3]
    state = read_state(state_path)
    entries = state.get(list_key)
    if not isinstance(entries, list):
        return
    entries[:] = [entry for entry in entries if not (isinstance(entry, dict) and entry.get(field) == value)]
    write_state_atomically(state_path, state)


def handle_increment(arguments: list[str]) -> None:
    state_path, counter_key = arguments[0], arguments[1]
    state = read_state(state_path)
    state[counter_key] = state.get(counter_key, 0) + 1
    write_state_atomically(state_path, state)
    print(state[counter_key])


def handle_check_flag(arguments: list[str]) -> None:
    state_path, flag_key = arguments[0], arguments[1]
    state = read_state(state_path)
    print('true' if state.get(flag_key, False) else 'false')


def _owed_rules(owed: list, violated_rules: list, keep: bool) -> list:
    """The rules a file still owes after this record, the new ones replacing the old.

    With `keep`, a refusal adds to what the file owes instead. A rule the next
    proposal dropped was not answered by a write that landed, so it stays
    pending until one does (review CR-300).
    """
    if not keep:
        return violated_rules
    return list(dict.fromkeys(owed + violated_rules))


def _set_pending(pending: dict, file_path: str, rules: list) -> None:
    """An empty list clears the key, so a settled file leaves nothing behind."""
    if rules:
        pending[file_path] = rules
        return
    pending.pop(file_path, None)


def _landing_agent(flags: list[str]) -> str:
    """The subagent a landed write came from (`--agent=<id>`), '' for the session's own agent."""
    return next((flag.split('=', 1)[1] for flag in flags if flag.startswith('--agent=')), '')


def _set_landing_agent(state: dict, file_path: str, agent: str) -> None:
    """Who left a finding on disk: a subagent's id, or nothing for the session's own agent.

    The end-of-turn gate holds a session for what its own checkout holds. A
    finding a subagent left in ANOTHER worktree is owed to that worktree's
    judge (the factory's gate, a CI run), not to the session that dispatched
    the agent, which may have no right to touch that code at all.
    """
    owners = state.setdefault('landed_agents', {})
    owners.pop(file_path, None)
    if agent:
        owners[file_path] = agent


def _record_verdicts(state: dict, arguments: list[str], violated_rules: list) -> None:
    """The file's pending verdicts, and with `--landed` what is on its disk.

    The pending verdicts are replaced on every write: a rule no longer in the
    list was answered (fixed or ignored) by the hook before this call, once,
    and must not be answered again on the next write. An empty list clears
    the key, so a settled file leaves nothing behind.

    A refusal the pre-write gate records (`--keep`) never landed. What a
    write left on disk is kept apart, under `landed_violations`, and only a
    post-write says `--landed`: the end-of-turn gate (CR-259) and the disk
    mark (CR-313) read that, never the pending verdicts.
    """
    file_path, flags = arguments[1], arguments[4:]
    pending = state.setdefault('blocked_violations', {})
    _set_pending(pending, file_path, _owed_rules(pending.get(file_path, []), violated_rules, '--keep' in flags))
    advisory = next((json.loads(flag[len('--advisory='):]) for flag in flags if flag.startswith('--advisory=')), None)
    if advisory is not None:
        _set_pending(state.setdefault('advisory_violations', {}), file_path, advisory)
    if '--landed' in flags:
        _set_pending(state.setdefault('landed_violations', {}), file_path, violated_rules)
        _set_landing_agent(state, file_path, _landing_agent(flags) if violated_rules else '')


def handle_record_violation(arguments: list[str]) -> None:
    """Record, and with `--detect` also print the cross-file patterns.

    The hook always detected right after recording, from a second interpreter
    start that re-read the state this one had just written. The state is in
    hand here; printing the patterns from it is the same answer one process
    earlier.
    """
    state_path, file_path, directory = arguments[0], arguments[1], arguments[2]
    violated_rules = json.loads(arguments[3])
    state = read_state(state_path)
    _record_verdicts(state, arguments, violated_rules)
    violation_patterns = state.setdefault('patterns', {})
    _track_violation_patterns(violation_patterns, violated_rules, directory, file_path)
    write_state_atomically(state_path, state)
    if '--detect' in arguments[4:]:
        for pattern_description in _find_cross_file_patterns(violation_patterns):
            print(pattern_description)


def handle_detect_patterns(arguments: list[str]) -> None:
    state = read_state(arguments[0])
    violation_patterns = state.get('patterns', {})
    detected_patterns = _find_cross_file_patterns(violation_patterns)
    for pattern_description in detected_patterns:
        print(pattern_description)


def _pluralize(count: int, singular: str, plural_form: str = None) -> str:
    form = plural_form or singular + 's'
    return f'{count} {singular}' if count == 1 else f'{count} {form}'


def _landed_lines(state: dict) -> list:
    landed = state.get('landed_violations') or {}
    return [f'- {path}: ' + '; '.join(str(finding) for finding in findings[:5])
            for path, findings in sorted(landed.items())[:10]]


def _red_run_lines(state: dict) -> list:
    runs = [run for run in state.get('failed_test_runs') or [] if isinstance(run, dict)]
    commands = [run.get('command') for run in runs if run.get('command')]
    return [f'- red test run still unresolved: {command}' for command in commands[-5:]]


def _compaction_instructions(state: dict) -> str:
    """What the compaction summary must keep, from the gate's open items.

    A PreCompact hook's stdout is the instruction for the summary
    (hooks reference, PreCompact output), and its systemMessage is
    discarded. The open items are what the end-of-turn and dismissal gates
    hold the session to: a finding that landed and is still on disk, and a
    test run that ended red. Nothing open, nothing printed.
    """
    lines = _landed_lines(state) + _red_run_lines(state)
    if not lines:
        return ''
    return ('Keep these open AI Craftsman items in the summary, verbatim, as unfinished work: '
            'the session must still fix each one or say why it stays.\n' + '\n'.join(lines))


def handle_pre_compact(arguments: list[str]) -> None:
    """Print the summary instructions, and forget the advisory findings said.

    The summary keeps what the instructions name and no hook message, so after
    a compaction the model has not heard any advisory finding: the next write
    of each file says it again (CR-471).
    """
    state = read_state(arguments[0]) or {}
    instructions = _compaction_instructions(state)
    if state.pop('advisory_said', None) is not None:
        write_state_atomically(arguments[0], state)
    if instructions:
        print(instructions[:9000])


def handle_get_previous_violations(arguments: list[str]) -> None:
    state_path, file_path = arguments[0], arguments[1]
    state = read_state(state_path)
    previous_rules = state.get('blocked_violations', {}).get(file_path, [])
    print(' '.join(previous_rules))
    if '--with-advisory' in arguments[2:]:
        print(' '.join(state.get('advisory_violations', {}).get(file_path, [])))


def handle_read_session_metrics(arguments: list[str]) -> None:
    """Counts for the session row, read from the keys hooks actually write.

    This read `agent_invocations`, `team_type` and `completed_tasks`, three
    keys no hook has ever written, so sessions.agents_spawned held [] on every
    row. The subagent gate writes `subagent_count` and `subagent_activity` on
    every SubagentStop: those are the same facts under the names that exist.
    """
    state_path = arguments[0]
    state = read_state(state_path)
    activity = state.get('subagent_activity', [])
    agent_types = sorted({
        entry.get('agent_type', '') for entry in activity if isinstance(entry, dict)
    } - {''})
    print(state.get('subagent_count', 0))
    print(','.join(agent_types))


def _shared_state_path() -> str:
    return os.path.join(runtime_paths.data_dir(), 'session-state.json')


def _environment_session_id() -> str:
    return runtime_paths.session_id()


def _resolve_session_state_path() -> str:
    return runtime_paths.state_path()


# Only a passing test run (the hook, which names the path it resolved from
# the payload) clears these. A skill asking without a path cannot restore
# evidence a failing run revoked (review of 4.12.0, CR-204 F7), nor turn a run
# that exited 0 having tested nothing into evidence (CR-255).
SKILL_REFUSALS = (
    ('last_test_failed', 'refused: a test run failed in this session after the last pass; '
                         're-run the suite green to restore the verification evidence'),
    ('last_test_empty', 'refused: the last test run in this session ran no test (a script that only echoes, '
                        'every test skipped, or no assertion); run the real suite to record the verification evidence'),
)


def _skill_refusal(state: dict) -> str:
    return next((message for flag, message in SKILL_REFUSALS if state.get(flag)), '')


def mark_verified(state: dict) -> None:
    """Record the evidence and lift every refusal a passing run answers."""
    import datetime

    state['last_test_failed'] = False
    state['last_test_empty'] = False
    state['verified'] = True
    state['verified_at'] = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def handle_set_verified(arguments: list[str]) -> None:
    """Set verified=true in session state.

    The path is the argument when given (the hook already resolved this
    session's file from the payload it received); otherwise it is resolved
    from the bridge file and the environment, for skills running in the Bash
    tool.
    """
    state_path = arguments[0] if arguments else _resolve_session_state_path()
    state = read_state(state_path)
    refusal = '' if arguments else _skill_refusal(state)
    if refusal:
        print(refusal, file=sys.stderr)
        sys.exit(1)
    mark_verified(state)
    write_state_atomically(state_path, state)
    print(f'verified=true at {state_path}')


COMMAND_HANDLERS = {
    'read': handle_read,
    'read-json': handle_read_json,
    'hold': handle_hold,
    'take-held': handle_take_held,
    'take-unseen-techniques': handle_take_unseen_techniques,
    'take-advisory-news': handle_take_advisory_news,
    'write': handle_write,
    'merge': handle_merge,
    'append': handle_append,
    'list-upsert': handle_list_upsert,
    'list-remove': handle_list_remove,
    'increment': handle_increment,
    'check-flag': handle_check_flag,
    'record-violation': handle_record_violation,
    'detect-patterns': handle_detect_patterns,
    'pre-compact': handle_pre_compact,
    'get-previous-violations': handle_get_previous_violations,
    'read-session-metrics': handle_read_session_metrics,
    'set-verified': handle_set_verified,
}

if __name__ == '__main__':
    available_commands = '|'.join(COMMAND_HANDLERS)
    if len(sys.argv) < 2 or sys.argv[1] not in COMMAND_HANDLERS:
        print(f"Usage: {sys.argv[0]} <{available_commands}> [args...]", file=sys.stderr)
        sys.exit(1)
    try:
        COMMAND_HANDLERS[sys.argv[1]](sys.argv[2:])
    except Exception as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
