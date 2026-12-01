#!/usr/bin/env python3
"""Offline derivation from fixed completed-run logs and the one saved jobs read.

No network, native commands, benchmark, artifact download or Git mutation.
"""
from collections import Counter
from datetime import datetime, timezone
from decimal import Decimal
import hashlib
import json
from pathlib import Path
import re
import subprocess
from zoneinfo import ZoneInfo

DEST = Path(__file__).resolve().parent
ROOT = DEST.parent.parent
LOGS = Path('/home/malcolmjones/.local/share/jones-code-reports/test-efficiency-20261024/codexbar-breakdown')
HEAD = '951c99a96b052e1a70898e75330554403bb643b3'
RUN = 40148474449
ROLE_IDS = {'producer':121034849021, 'shard0':121037780364, 'shard1':121037780442}
SUMMARY_FIELDS = {'Shard','Group size','Discovered test identities','Discovery manifest SHA256',
    'Selected manifest SHA256','Discovered selections','Selected selections','Selected groups',
    'First-pass successful groups','First-pass failed groups','Full-group retries','Recovered groups',
    'Timed out groups','Isolated selection retries','Test build seconds','Build artifact seconds',
    'Discovery seconds','Execution seconds','Total seconds'}

def sha(data):
    return hashlib.sha256(data).hexdigest()

def stamp(raw):
    # Preserve the seven fractional digits in GitHub log timestamps as integer ns.
    match = re.fullmatch(r'(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d{1,9}))?Z', raw)
    assert match, raw
    value = datetime.strptime(match[1], '%Y-%m-%dT%H:%M:%S').replace(tzinfo=timezone.utc)
    return int(value.timestamp()) * 10**9 + int((match[2] or '').ljust(9, '0'))

def seconds(start, end):
    return (stamp(end) - stamp(start)) / 10**9

def eastern(raw):
    return datetime.fromtimestamp(stamp(raw) / 10**9, timezone.utc).astimezone(
        ZoneInfo('America/New_York')).strftime('%Y-%m-%d %H:%M:%S %Z')

def digest_names(names):
    return sha(('\n'.join(sorted(names)) + '\n').encode())

raw_jobs = (DEST / 'completed-jobs.json').read_bytes()
api = json.loads(raw_jobs)
assert api['total_count'] == len(api['jobs']) == 9
assert all(job['head_sha'] == HEAD and job['conclusion'] == 'success'
           and job['status'] == 'completed' and job['run_id'] == RUN for job in api['jobs'])
api_jobs = {job['id']:job for job in api['jobs']}

def read_log(role):
    path = LOGS / f'run{RUN}-{role}.log'
    raw = path.read_bytes()
    assert len(raw) < 32 * 1024**2
    rows, events, summary, commands, swift_runs, skip_records, legacy = [], [], {}, [], [], [], []
    for line_number, text in enumerate(raw.decode().splitlines(), 1):
        timestamp, separator, message = text.partition(' ')
        if not separator or not re.fullmatch(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,9})?Z', timestamp):
            timestamp, message = None, text
        row = {'line':line_number, 'utc':timestamp, 'message':message}
        rows.append(row)
        if message.startswith('Swift test evidence: '):
            event = json.loads(message.removeprefix('Swift test evidence: '))
            assert event['schema'] == 'codexbar.swift-test-evidence/v1'
            events.append({'line':line_number, 'utc':timestamp, 'data':event})
            continue
        if message.startswith('- ') and ': ' in message:
            key, value = message[2:].split(': ', 1)
            if key in SUMMARY_FIELDS:
                summary[key] = value
        if message.startswith('+ swift '):
            commands.append({'line':line_number, 'utc':timestamp, 'command':message[2:]})
        found = re.search(r'Test run with (\d+) tests?(?: in \d+ suites?)? passed after ([\d.]+) seconds', message)
        if found:
            swift_runs.append({'line':line_number, 'reported_tests':int(found[1]),
                               'reported_seconds':float(found[2])})
        framework = ('Swift Testing' if re.match(r'^➜ Test .* skipped[.:]', message) else
                     'XCTest' if re.match(r"^Test Case '.+' skipped ", message) else None)
        if framework:
            assert len(message) < 2048
            skip_records.append({'line':line_number, 'framework':framework, 'message':message})
        if len(rows) > 1 and rows[-2]['message'].startswith("Test Suite 'Selected tests' passed"):
            found = re.match(r'\s*Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures?', message)
            assert found, message[:200]
            legacy.append({'line':line_number, 'selected':int(found[1]),
                           'skipped':int(found[2] or 0), 'failures':int(found[3])})
    return {'source':{'path':str(path), 'sha256':sha(raw), 'bytes':len(raw), 'lines':len(rows)},
            'rows':rows, 'events':events, 'summary':summary, 'commands':commands,
            'swift_runs':swift_runs, 'skip_records':skip_records, 'legacy':legacy}

parsed = {role:read_log(role) for role in ROLE_IDS}

def one_event(role, name):
    values = [item for item in parsed[role]['events'] if item['data']['event'] == name]
    assert len(values) == 1, (role, name, len(values))
    return values[0]

def one_line(role, text):
    values = [row for row in parsed[role]['rows'] if row['message'].startswith(text)]
    assert len(values) == 1, (role, text, len(values))
    return values[0]

def step(role, name):
    values = [item for item in api_jobs[ROLE_IDS[role]]['steps'] if item['name'] == name]
    assert len(values) == 1
    item = values[0]
    return {**item, 'seconds':seconds(item['started_at'], item['completed_at']),
            'timestamp_resolution_seconds':1}

export = one_event('producer', 'build-exported')['data']
preflight = one_event('producer', 'native-tool-preflight')['data']
postbuild = one_event('producer', 'native-compatibility-produced')['data']
assert preflight['host_status'] == preflight['status'] == postbuild['status'] == 'complete'
assert preflight['build_allowed'] is True
discovery = one_event('producer', 'discovery')['data']
assert digest_names(discovery['test_ids']) == discovery['sha256']
assert len(discovery['test_ids']) == len(set(discovery['test_ids'])) == 7358
assert export['identity']['profile'] == 'normal' and export['identity']['run_id'] == str(RUN)
assert export['identity']['run_attempt'] == '1'
assert export['manifest_sha256'] == 'f035b43ba33d3a5501d9b34b449afee09ff21bf4bc3c1a738cffa430bee29420'

by_role, selected_sets, all_attempts = {}, {}, []
for role, job_id in ROLE_IDS.items():
    parsed_role = parsed[role]
    job = api_jobs[job_id]
    summary = parsed_role['summary']
    attempts = [item for item in parsed_role['events'] if item['data']['event'] == 'attempt']
    all_attempts.extend(attempts)
    harness = {name:float(summary[name]) for name in (
        'Test build seconds', 'Build artifact seconds', 'Discovery seconds', 'Execution seconds', 'Total seconds')}
    assert all(int(summary[name]) == 0 for name in (
        'First-pass failed groups', 'Full-group retries', 'Recovered groups', 'Timed out groups', 'Isolated selection retries'))
    assert all(item['data']['exit_code'] == 0 and item['data']['error'] is None
               and item['data']['attempt'] == 'first' for item in attempts)
    test_commands = [item for item in parsed_role['commands'] if item['command'].startswith('swift test ')]
    build_commands = [item for item in parsed_role['commands'] if item['command'].startswith('swift build ')]
    assert all('--skip-build' in item['command'] for item in test_commands)
    native = {'preflight':preflight, 'postbuild':postbuild} if role == 'producer' else {
        'host_precheck':one_event(role, 'native-host-precheck')['data'],
        'verification':one_event(role, 'native-compatibility')['data']}
    if role == 'producer':
        assert len(build_commands) == 1 and build_commands[0]['command'] == 'swift build --build-tests'
        assert not attempts and harness['Execution seconds'] == 0
        native_seconds = sum(value[key] for value in native.values() for key in ('host_seconds', 'closure_seconds'))
        compile_line = one_line(role, 'Build complete!')
        compile_seconds = float(re.fullmatch(r'Build complete! \(([\d.]+)s\)', compile_line['message'])[1])
        phases = {'compile_swift_reported_seconds':compile_seconds,
                  'compile_harness_reported_seconds':harness['Test build seconds'],
                  'native_preflight_host_seconds':preflight['host_seconds'],
                  'native_preflight_closure_seconds':preflight['closure_seconds'],
                  'native_postbuild_host_seconds':postbuild['host_seconds'],
                  'native_postbuild_closure_seconds':postbuild['closure_seconds'],
                  'native_total_seconds':native_seconds, 'export_seconds':export['seconds'],
                  'upload_step':step(role, 'Upload compiled macOS tests')}
        upload_start = one_line(role, 'Beginning upload of artifact content to blob storage')
        upload_end = one_line(role, 'Finished uploading artifact content to blob storage!')
        phases['upload_blob_log_interval_seconds'] = seconds(upload_start['utc'], upload_end['utc'])
        phases['upload_blob_log_boundaries'] = [upload_start, upload_end]
    else:
        assert not build_commands and harness['Test build seconds'] == 0
        assert not any(row['message'].startswith('Build complete!') for row in parsed_role['rows'])
        assert native['host_precheck']['status'] == 'complete'
        proof = native['verification']
        assert proof['status'] == 'verified' and proof['mode'] == 'complete-fingerprint'
        assert proof['producer_image'] == export['identity']['image_version'] == '20261013.0424.1'
        assert proof['worker_image'] == '20261021.0445.8'
        assert proof['work'] == postbuild['work']
        assert proof['work']['attempted_edges'] == proof['work']['resolved_edges'] == 9597
        assert proof['work']['images'] == 85
        restore = one_event(role, 'build-restored')['data']
        assert restore['archive_sha256'] == export['archive_sha256']
        assert restore['payload_bytes'] == export['payload_bytes']
        differing = {key for key in export['identity'] if export['identity'][key] != restore['identity'][key]}
        assert differing == {'image_version'}
        assert restore['identity']['image_version'] == proof['worker_image']
        assert export['manifest_sha256'] in [match[1] for row in parsed_role['rows'] if
            (match := re.search(r'CODEXBAR_TEST_BUILD_MANIFEST_SHA256: ([0-9a-f]{64})', row['message']))]
        found = one_event(role, 'discovery')['data']
        assert found['test_ids'] == discovery['test_ids'] and found['sha256'] == discovery['sha256']
        selection = one_event(role, 'selection')['data']
        flattened = [name for group in selection['groups'] for name in group]
        assert len(flattened) == len(set(flattened)) == int(summary['Selected selections'])
        assert digest_names(flattened) == selection['sha256'] == summary['Selected manifest SHA256']
        assert [item['data']['selections'] for item in attempts] == selection['groups']
        assert len(attempts) == int(summary['Selected groups']) == int(summary['First-pass successful groups'])
        assert len(parsed_role['swift_runs']) == len(attempts)
        assert all('--no-parallel' in item['command'] for item in test_commands if '--filter ' in item['command'])
        selected_sets[role] = set(flattened)
        native_seconds = proof['host_seconds'] + proof['closure_seconds']
        download_start = one_line(role, 'Starting download of artifact to:')
        download_end = one_line(role, 'Artifact download completed successfully.')
        phases = {'compile_harness_reported_seconds':0, 'native_host_seconds':proof['host_seconds'],
                  'native_closure_seconds':proof['closure_seconds'], 'native_total_seconds':native_seconds,
                  'download_step':step(role, 'Download exact producer build'),
                  'download_log_interval_seconds':seconds(download_start['utc'], download_end['utc']),
                  'download_log_boundaries':[download_start, download_end],
                  'restore_inclusive_seconds':restore['seconds'],
                  'restore_integrity_extraction_install_bookkeeping_residual_seconds':restore['seconds'] - native_seconds,
                  'selection_sha256':selection['sha256'], 'groups':selection['groups'],
                  'discovery_after_native_verification':one_event(role, 'discovery')['line'] > one_event(role, 'native-compatibility')['line']}
    fixture_cleanup = one_line(role, 'Fixture scratch parent removed and absence verified:')
    final_total = one_line(role, '- Total seconds:')
    transfer_cleanup = step(role, 'Remove runner-local compiled test transfer')
    assert transfer_cleanup['conclusion'] == 'success'
    legacy = parsed_role['legacy']
    assert all(item['failures'] == 0 for item in legacy)
    skips = Counter(item['framework'] for item in parsed_role['skip_records'])
    assert sum(item['skipped'] for item in legacy) == skips['XCTest']
    phases.update(discovery_harness_reported_seconds=harness['Discovery seconds'],
                  execution_harness_reported_seconds=harness['Execution seconds'],
                  attempt_execution_sum_seconds=float(sum((Decimal(str(item['data']['elapsed_seconds'])) for item in attempts), Decimal(0))),
                  harness_total_reported_seconds=harness['Total seconds'])
    by_role[role] = {'job_id':job_id, 'job_url':job['html_url'], 'name':job['name'],
        'started_at_utc':job['started_at'], 'completed_at_utc':job['completed_at'],
        'started_at_eastern':eastern(job['started_at']), 'completed_at_eastern':eastern(job['completed_at']),
        'active_job_seconds':seconds(job['started_at'], job['completed_at']),
        'phases':phases, 'harness_summary':summary, 'native':native,
        'step_evidence':job['steps'], 'log':parsed_role['source'],
        'result_evidence':{'first_attempt_groups':len(attempts), 'failed_attempts':0,
            'swift_testing_successful_run_summaries':len(parsed_role['swift_runs']),
            'swift_testing_reported_test_count':sum(item['reported_tests'] for item in parsed_role['swift_runs']),
            'swift_testing_zero_test_run_summaries':sum(item['reported_tests'] == 0 for item in parsed_role['swift_runs']),
            'xctest_selected_cases':sum(item['selected'] for item in legacy),
            'xctest_skipped_cases':sum(item['skipped'] for item in legacy),
            'xctest_failures':sum(item['failures'] for item in legacy), 'skip_records':parsed_role['skip_records']},
        'command_evidence':{'build_commands':build_commands, 'test_command_count':len(test_commands),
            'all_test_commands_skip_build':True, 'group_no_parallel_command_count':sum('--no-parallel' in item['command'] for item in test_commands)},
        'cleanup':{'fixture_absence_log':fixture_cleanup, 'transfer_step':transfer_cleanup,
            'fixture_wrapper_tail_log_interval_seconds':seconds(final_total['utc'], fixture_cleanup['utc']),
            'restored_build_cleanup':'source-bound successful finally path verifies exact directory identity and absence; not separately timed' if role != 'producer' else 'not applicable',
            'restored_cleanup_inside_execution_and_total_timers':role != 'producer',
            'last_attempt_to_summary_upper_bound_seconds':seconds(attempts[-1]['utc'], final_total['utc']) if attempts else None}}

assert selected_sets['shard0'].isdisjoint(selected_sets['shard1'])
assert len(selected_sets['shard0'] | selected_sets['shard1']) == 697
assert len(all_attempts) == 175
mac_seconds = sum(item['active_job_seconds'] for item in by_role.values())
mac_critical = by_role['producer']['active_job_seconds'] + max(by_role[role]['active_job_seconds'] for role in ('shard0','shard1'))
name_jobs = {job['name']:job for job in api['jobs']}
job_duration = lambda name:seconds(name_jobs[name]['started_at'], name_jobs[name]['completed_at'])
ci_critical = max(job_duration('changes') + mac_critical, job_duration('lint'),
    *(job_duration('changes') + job_duration(name) for name in (
        'build-linux-musl-cli','build-linux-cli (linux-x64, ubuntu-24.04)',
        'build-linux-cli (linux-arm64, ubuntu-24.04-arm)'))) + job_duration('lint-build-test')
source_files = ['.github/workflows/ci.yml','Scripts/ci_swift_test_by_suite.py','Scripts/ci_swift_test_artifact.py','Scripts/ci_swift_test_native.py']
source_hashes = {}
for name in source_files:
    committed = subprocess.check_output(['git','show',HEAD+':'+name], cwd=ROOT)
    assert (ROOT/name).read_bytes() == committed
    source_hashes[name] = sha(committed)

record = {'schema':'codexbar.compiled-test-qualified-run/v1', 'repository':'Jones-Systems/CodexBar',
    'run_id':RUN, 'run_url':f'https://github.com/Jones-Systems/CodexBar/actions/runs/{RUN}',
    'pr_url':'https://github.com/Jones-Systems/CodexBar/pull/40', 'qualified_pr_head':HEAD,
    'checkout_source_revision':export['identity']['source_revision'],
    'checkout_revision_note':'GitHub pull_request merge checkout; jobs API head_sha binds the PR head, which differs from the merge checkout SHA.',
    'all_nine_exact_head_jobs_success':True,
    'required_jobs':[{key:job[key] for key in ('id','name','head_sha','conclusion','started_at','completed_at')} for job in api['jobs']],
    'jobs_api_provenance':{'path':str(DEST/'completed-jobs.json'), 'sha256':sha(raw_jobs),
        'bytes':len(raw_jobs), 'completed_run_read_count':1, 'polling':False},
    'qualified_source_sha256':source_hashes, 'artifact':export,
    'discovery':{'sha256':discovery['sha256'], 'identities':7358, 'all_three_arrays_equal':True,
        'normal_selected_selections':697, 'worker_partitions_disjoint':True, 'worker_partition_union_count':697,
        'groups':175, 'attempt_selections_exactly_match_groups':True, 'all_first_pass':True,
        'retries':0, 'timeouts':0}, 'jobs':by_role,
    'totals':{'mac_active_job_seconds':mac_seconds, 'mac_runner_minutes':mac_seconds/60,
        'mac_dependency_critical_path_excluding_interjob_gaps_seconds':mac_critical,
        'mac_observed_span_including_interjob_gaps_seconds':seconds(by_role['producer']['started_at_utc'],max(item['completed_at_utc'] for item in by_role.values())),
        'required_workflow_dependency_critical_path_excluding_interjob_gaps_seconds':ci_critical,
        'required_workflow_observed_span_including_interjob_gaps_seconds':seconds(
            min(job['started_at'] for job in api['jobs']), max(job['completed_at'] for job in api['jobs'])),
        'native_collection_all_jobs_seconds':sum(item['phases']['native_total_seconds'] for item in by_role.values()),
        'native_collection_all_jobs_runner_minutes':sum(item['phases']['native_total_seconds'] for item in by_role.values())/60,
        'harness_execution_reported_seconds':sum(item['phases']['execution_harness_reported_seconds'] for item in by_role.values()),
        'harness_execution_attempt_sum_seconds':sum(item['phases']['attempt_execution_sum_seconds'] for item in by_role.values()),
        'mac_jobs_above_390_seconds':[item['name'] for item in by_role.values() if item['active_job_seconds']>390]},
    'historical_unpaired_reference':{'run_id':40111837084, 'mac_runner_minutes_reported':49.6333,
        'mac_longest_job_seconds':1587, 'harness_build_seconds':[783.8,810.8],
        'harness_execution_seconds':[661.9,509.9], 'groups':175, 'cache_misses':2,
        'current_minus_historical_runner_minutes_from_rounded_reference':mac_seconds/60-49.6333,
        'current_minus_historical_runner_percent_from_rounded_reference':(mac_seconds/60/49.6333-1)*100,
        'current_minus_historical_critical_path_seconds':mac_critical-1587,
        'provenance':'Owner-supplied historical completed normal-run figures; no additional historical API read.',
        'controlled_savings_claim':False},
    'interpretation':[
        'Job/step API timestamps have one-second resolution. Runner-minutes are sums of active job intervals, not billing-rounded or OS-multiplied credits.',
        'Mac critical path is producer duration plus the longer dependent shard duration. The current workflow critical path additionally includes changes and aggregate; independent lint and gated Linux branches are shorter. Interjob queue/dispatch gaps are excluded.',
        'Swift Build complete timing and harness build timing measure different boundaries; keep both. Harness summary timings are rounded to 0.1 seconds.',
        'Worker restore inclusive timing contains native host precheck and staged closure. Subtracted residual includes manifest/archive integrity, extraction, install and bookkeeping, not an isolated extraction benchmark.',
        'Worker execution and total timings include restored-build cleanup. Last-attempt-to-summary interval is an upper bound, not a dedicated cleanup measurement. Fixture-wrapper cleanup and transfer cleanup are separate.',
        'Swift Testing successful-run reported counts include its own parameter/skip reporting semantics; do not equate their sum with discovery identities or claim every discovered identity executed.',
        'Normal profile qualifies. Opt-in native UI/live-proof skips remain skips; full-profile hosted qualification, installed app behavior and scheduled execution are not proved here.',
        'Current producer restored a prior-prefix SwiftPM cache; historical reference had two misses. Source/image/cache/load are unpaired. Numeric differences do not establish controlled savings or long-term cache effectiveness.',
        'This completed run proves one compiled artifact verified by both skip-build shards across two image revisions. PR41 product integration still needs its own qualification.',
        'No additional benchmark, artifact download, native execution, agent, watcher, remote/source/index mutation, merge or install was performed.'
    ]}
cache_rows = [row for row in parsed['producer']['rows'] if any(row['message'].startswith(prefix) for prefix in (
    'Cache restored from key:', 'Cache saved with key:', 'Cache Size:'))]
record['cache_evidence'] = cache_rows
restored_key = one_line('producer', 'Cache restored from key:')['message'].split(': ',1)[1]
saved_key = one_line('producer', 'Cache saved with key:')['message'].split(': ',1)[1]
record['cache_restored_and_saved_keys_differ'] = restored_key != saved_key
outer_upload = [row for row in parsed['producer']['rows'] if row['message'].startswith('Artifact swift-test-build-')
                and 'has been successfully uploaded! Final size is' in row['message']]
assert len(outer_upload) == 1
found = re.search(r'Final size is (\d+) bytes\. Artifact ID is (\d+)', outer_upload[0]['message'])
record['artifact_upload_outer_zip'] = {'bytes':int(found[1]),
    'sha256':one_line('producer', 'SHA256 digest of uploaded artifact is ')['message'].split()[-1],
    'artifact_id':int(found[2]), 'derived_from_producer_log':True, 'upload_log':outer_upload[0]}
receipt = DEST/'receipt.json'
receipt.write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
assert receipt.stat().st_size < 1024**2
(DEST/'receipt.sha256').write_text(sha(receipt.read_bytes()) + '  receipt.json\n')
print(json.dumps({'receipt':str(receipt), 'sha256':sha(receipt.read_bytes()), 'bytes':receipt.stat().st_size,
    'mac_runner_minutes':mac_seconds/60, 'mac_critical_path_seconds':mac_critical,
    'workflow_critical_path_seconds':ci_critical, 'groups':175, 'all_nine_success':True}))
