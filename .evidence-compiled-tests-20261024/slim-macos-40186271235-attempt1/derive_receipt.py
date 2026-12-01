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
LOGS = DEST
HEAD = 'ba523f60b7161e70a3afd201f87d49dd2b0e37fe'
RUN = 40186271235
ROLE_IDS = {'producer':121147664261, 'shard0':121150862828, 'shard1':121150862820}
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

raw_jobs = (DEST / 'completed-attempt1-jobs.json').read_bytes()
api = json.loads(raw_jobs)
assert api['total_count'] == len(api['jobs']) == 9
assert all(job['head_sha'] == HEAD and job['run_attempt'] == 1
           and job['status'] == 'completed' and job['run_id'] == RUN for job in api['jobs'])
assert all(job['conclusion'] == 'success' for job in api['jobs'] if job['id'] in ROLE_IDS.values())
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
discovery_count = len(discovery['test_ids'])
assert discovery_count == len(set(discovery['test_ids'])) == int(parsed['producer']['summary']['Discovered test identities']) == 6675
assert export['identity']['profile'] == 'normal' and export['identity']['run_id'] == str(RUN)
assert export['identity']['run_attempt'] == '1'
assert export['manifest_sha256'] == '56cef9702cc097032eb70efdfdca5f0ad6bf366e44561886318eb14d14804078'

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
        assert proof['producer_image'] == export['identity']['image_version'] == '20261021.0445.8'
        assert proof['worker_image'] == '20261021.0445.8'
        assert proof['work'] == postbuild['work']
        assert proof['work']['attempted_edges'] == proof['work']['resolved_edges'] == 9566
        assert proof['work']['images'] == 85
        restore = one_event(role, 'build-restored')['data']
        assert restore['archive_sha256'] == export['archive_sha256']
        assert restore['payload_bytes'] == export['payload_bytes']
        differing = {key for key in export['identity'] if export['identity'][key] != restore['identity'][key]}
        assert restore['identity'].keys() == export['identity'].keys()
        assert differing == set()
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

assert all(int(parsed[role]['summary']['Discovered selections']) == 677 for role in ('shard0','shard1'))
assert all(int(parsed[role]['summary']['Discovered test identities']) == discovery_count for role in ROLE_IDS)
assert selected_sets['shard0'].isdisjoint(selected_sets['shard1'])
assert len(selected_sets['shard0'] | selected_sets['shard1']) == 677
assert len(all_attempts) == 170
mac_seconds = sum(item['active_job_seconds'] for item in by_role.values())
mac_critical = by_role['producer']['active_job_seconds'] + max(by_role[role]['active_job_seconds'] for role in ('shard0','shard1'))
name_jobs = {job['name']:job for job in api['jobs']}
job_duration = lambda name:seconds(name_jobs[name]['started_at'], name_jobs[name]['completed_at'])
ci_critical = max(job_duration('changes') + mac_critical, job_duration('lint'),
    *(job_duration('changes') + job_duration(name) for name in (
        'build-linux-musl-cli','build-linux-cli (linux-x64, ubuntu-24.04)',
        'build-linux-cli (linux-arm64, ubuntu-24.04-arm)'))) + job_duration('lint-build-test')
source_files = ['.github/workflows/ci.yml','Scripts/ci_swift_test_by_suite.py','Scripts/ci_swift_test_artifact.py','Scripts/ci_swift_test_native.py','Scripts/test.sh','Scripts/test_profiles.py','Scripts/test_profiles.json','Scripts/fixture_process_anchor.py','Package.swift','Package.resolved']
source_hashes = {}
for name in source_files:
    committed = subprocess.check_output(['git','show',HEAD+':'+name], cwd=ROOT)
    source_hashes[name] = sha(committed)

record = {'schema':'codexbar.compiled-test-completed-mac-run/v1', 'authority_effect':'none', 'repository':'Jones-Systems/CodexBar',
    'run_id':RUN, 'run_url':f'https://github.com/Jones-Systems/CodexBar/actions/runs/{RUN}',
    'pr_url':'https://github.com/Jones-Systems/CodexBar/pull/41', 'pr_head':HEAD, 'mac_measurement_attempt':1,
    'checkout_source_revision':export['identity']['source_revision'],
    'checkout_revision_note':'GitHub pull_request merge checkout; jobs API head_sha binds the PR head, which differs from the merge checkout SHA.',
    'attempt1_all_nine_exact_head_jobs_success':False, 'attempt1_all_three_macos_success':True,
    'required_jobs':[{key:job[key] for key in ('id','name','head_sha','run_attempt','conclusion','started_at','completed_at')} for job in api['jobs']],
    'jobs_api_provenance':{'path':str(DEST/'completed-attempt1-jobs.json'), 'sha256':sha(raw_jobs),
        'bytes':len(raw_jobs), 'completed_run_read_count':1, 'polling':False},
    'source_at_pr_head_sha256':source_hashes, 'artifact':export,
    'discovery':{'sha256':discovery['sha256'], 'identities':discovery_count, 'test_ids':discovery['test_ids'], 'all_three_arrays_equal':True,
        'normal_selected_selections':677, 'worker_partitions_disjoint':True, 'worker_partition_union_count':677,
        'groups':170, 'attempt_selections_exactly_match_groups':True, 'all_first_pass':True,
        'retries':0, 'timeouts':0}, 'jobs':by_role,
    'totals':{'mac_active_job_seconds':mac_seconds, 'mac_runner_minutes':mac_seconds/60,
        'mac_dependency_critical_path_excluding_interjob_gaps_seconds':mac_critical,
        'mac_observed_span_including_interjob_gaps_seconds':seconds(by_role['producer']['started_at_utc'],max(item['completed_at_utc'] for item in by_role.values())),
        'attempt1_workflow_dependency_critical_path_excluding_interjob_gaps_seconds':ci_critical,
        'attempt1_workflow_observed_span_including_interjob_gaps_seconds':seconds(
            min(job['started_at'] for job in api['jobs']), max(job['completed_at'] for job in api['jobs'])),
        'native_collection_all_jobs_seconds':sum(item['phases']['native_total_seconds'] for item in by_role.values()),
        'native_collection_all_jobs_runner_minutes':sum(item['phases']['native_total_seconds'] for item in by_role.values())/60,
        'harness_execution_reported_seconds':sum(item['phases']['execution_harness_reported_seconds'] for item in by_role.values()),
        'harness_execution_attempt_sum_seconds':sum(item['phases']['attempt_execution_sum_seconds'] for item in by_role.values()),
        'mac_jobs_above_390_seconds':[item['name'] for item in by_role.values() if item['active_job_seconds']>390]},
    'interpretation':[
        'Only original completed attempt-1 Mac job IDs count as executed Mac work. Attempt-2 cloned/inherited Mac records are never added to runner time.',
        'Attempt 1 failed only the musl SDK installer and aggregate. Root-supplied completed attempt-2 qualification receipt establishes all required jobs green after a targeted musl rerun; this analysis does not poll or independently fetch the retry.',
        'Job/step API timestamps have one-second resolution. Runner-minutes sum active Mac job intervals, without billing rounding or OS credit multipliers.',
        'Mac dependency critical path is producer plus longer dependent shard, excluding queue/dispatch gaps. Attempt-1 workflow DAG adds changes and its failed aggregate; that number is not all-required-green latency.',
        'Swift internal build and harness build timers have different boundaries. Harness summaries are rounded to 0.1 seconds.',
        'Inclusive worker restore contains host precheck and staged closure. Subtracted residual includes integrity, extraction, install and bookkeeping; extraction alone was not instrumented.',
        'Worker execution/total includes restored-build cleanup. Last-attempt-to-summary and fixture-wrapper tails are upper-bound/combined intervals, not isolated deletion timers.',
        'Swift Testing reported test counts retain framework parameter/skip semantics and do not equal discovery or prove every discovered identity executed.',
        'Both current workers use complete-fingerprint verification on the same image revision. PR40 additionally demonstrated different-image compatibility; neither run uses exact-image fallback.',
        'Product and PR40 runs restored distinct prior-source prefix caches; neither is cold or exact-source warm. Source/profile/Package hashes, producer image, runner load and transfer timing differ. Comparisons are observed and unpaired, not causal slimming savings or long-term cache effectiveness.',
        'Whole-build artifact sizes are neither application bundle sizes nor a clean binary-size comparison. Discovery reductions are not source-line or byte reductions.',
        'This hosted normal-profile evidence does not prove full-profile or scheduled execution, installed-app behavior, native UI/live-account probes, or a cold-build/app-size result.',
        'No new benchmark, artifact download, native execution, agent, watcher, remote/source/index mutation, merge or install was performed.'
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

PRIOR_DIR = DEST.parent/'qualification-40148474449'
prior_raw = (PRIOR_DIR/'receipt.json').read_bytes()
assert sha(prior_raw) == '88536d840604e4a00438c4f037a3c7556ecf1aa9ecb2dd68ac302d2e2c0daa1a'
prior = json.loads(prior_raw)
root_qualification_path = Path('/home/malcolmjones/.local/share/jones-code-reports/test-efficiency-20261024/codexbar-breakdown/run40186271235-green-attempt2.json')
root_raw = root_qualification_path.read_bytes()
assert sha(root_raw) == 'a777198a2d98783a114c562a01a833e8fbf17cb4f72e7c49d2eb51cda97a3132'
root_qualification = json.loads(root_raw)
assert root_qualification['pr']['head'] == root_qualification['run']['head'] == HEAD
assert root_qualification['pr']['draft'] is False
assert root_qualification['run']['id'] == RUN and root_qualification['run']['attempt'] == 2
assert root_qualification['run']['status'] == 'completed' and root_qualification['run']['conclusion'] == 'success'
assert len(root_qualification['jobs']) == 9
assert all(j['status'] == 'completed' and j['conclusion'] == 'success' for j in root_qualification['jobs'])
root_jobs = {j['name']:j for j in root_qualification['jobs']}
for role in ROLE_IDS:
    original = api_jobs[ROLE_IDS[role]]
    inherited = root_jobs[original['name']]
    assert inherited['id'] != original['id']
    assert (original['started_at'],original['completed_at']) == (inherited['started_at'],inherited['completed_at'])
assert root_jobs['build-linux-musl-cli']['id'] == 121153914336
assert root_jobs['lint-build-test']['id'] == 121154735584
(DEST/'root-green-attempt2.json').write_bytes(root_raw)
record['root_supplied_qualification'] = {
    'source_path':str(root_qualification_path), 'retained_path':str(DEST/'root-green-attempt2.json'),
    'sha256':sha(root_raw), 'source':'root-supplied completed direct API readback, not child retry observation',
    'all_nine_exact_head_success':True, 'receipt':root_qualification,
    'mac_clone_timestamps_equal_original':True, 'mac_clones_counted_as_new_execution':False,
    'first_attempt_first_job_to_final_aggregate_span_including_queues_manual_recovery_seconds':seconds(
        min(job['started_at'] for job in api['jobs']),root_jobs['lint-build-test']['completed_at']),
    'targeted_musl_retry_active_seconds':seconds(root_jobs['build-linux-musl-cli']['started_at'],root_jobs['build-linux-musl-cli']['completed_at']),
    'final_aggregate_active_seconds':seconds(root_jobs['lint-build-test']['started_at'],root_jobs['lint-build-test']['completed_at']),
    'retry_inclusive_queue_excluded_workflow_critical_path':'not claimed; manual recovery is not the original workflow DAG',
    'successful_macos_branch_active_duration_including_changes_and_final_aggregate_lower_bound_seconds':
        job_duration('changes') + mac_critical + seconds(root_jobs['lint-build-test']['started_at'],root_jobs['lint-build-test']['completed_at'])}
record['read_ledger'] = json.loads((DEST/'read-ledger.json').read_text())
record['jobs_api_provenance']['attempt'] = 1
record['jobs_api_provenance']['initial_failed_transport_reads'] = 1
record['checkout_revision_note'] += ' Synthetic merge object is not present in this local object store; source helper hashes below bind PR head bytes rather than claiming an independently compared merge tree.'
assert export['identity']['source_revision'] == '2890af4f9bbe6e7d7c03d524c43ade5b33a07ac1'
assert source_hashes['Package.swift'] == export['identity']['package_sha256']
assert source_hashes['Package.resolved'] == export['identity']['resolved_sha256']
assert source_hashes['Scripts/test_profiles.json'] == export['identity']['profile_manifest_sha256']
for role in ROLE_IDS:
    record['jobs'][role]['discovery_event_line'] = one_event(role,'discovery')['line']
    record['jobs'][role]['event_line_references'] = [
        {'event':item['data']['event'],'line':item['line'],'utc':item['utc']}
        for item in parsed[role]['events'] if item['data']['event'] != 'attempt']
    # This reads a source-bound successful cleanup path, not the remote filesystem.
    record['jobs'][role]['test_results_source'] = 'exact raw job-log SHA256 and derivation assertions'
    native_events = record['jobs'][role]['native']
    if role != 'producer':
        record['jobs'][role]['restored_identity'] = one_event(role,'build-restored')['data']['identity']
        record['jobs'][role]['selection_event_line'] = one_event(role,'selection')['line']
        record['jobs'][role]['result_evidence']['swift_testing_run_summaries'] = parsed[role]['swift_runs']
        record['jobs'][role]['result_evidence']['xctest_run_summaries'] = parsed[role]['legacy']
        assert all(item['data']['event'] == 'attempt' for item in parsed[role]['events'] if item['data']['event'] == 'attempt')
    record['jobs'][role]['unassigned_job_overhead_minus_harness_seconds'] = record['jobs'][role]['active_job_seconds'] - record['jobs'][role]['phases']['harness_total_reported_seconds']
record['jobs']['producer']['cache_restore_step'] = step('producer','Restore SwiftPM build cache')
record['jobs']['producer']['locale_and_swift_format_step'] = step('producer','Check app locales and Swift formatting')
record['jobs']['producer']['cache_post_save_steps'] = [
    {**item,'seconds':seconds(item['started_at'],item['completed_at'])}
    for item in api_jobs[ROLE_IDS['producer']]['steps'] if item['name'].startswith('Post Restore SwiftPM build cache')]
record['cache_state'] = {
    'producer_restored_key':restored_key, 'producer_saved_key':saved_key,
    'prefix_restore_not_exact_source_hit':restored_key != saved_key,
    'cold_build':False, 'exact_source_warm_campaign':False,
    'worker_swiftpm_cache_restore_steps':0,
    'note':'Producer prefix cache restored; workers consume producer artifact without .build cache restore.'}
record['source_contract_comparison_to_pr40'] = {
    'native_collector_sha256_equal':source_hashes['Scripts/ci_swift_test_native.py'] == prior['qualified_source_sha256']['Scripts/ci_swift_test_native.py'],
    'artifact_helper_sha256_equal':source_hashes['Scripts/ci_swift_test_artifact.py'] == prior['qualified_source_sha256']['Scripts/ci_swift_test_artifact.py'],
    'harness_and_workflow_differ_for_product_integration':True,
    'harness_diff_scope':'Removal of obsolete full-profile --jsc-goldens command and call paths; native artifact lifecycle and group isolation retained.'}
def compare(before,after):
    return {'pr40':before,'slim_pr41':after,'slim_minus_pr40':after-before,
            'slim_minus_pr40_percent':(after/before-1)*100 if before else None}
comparison = {
    'design':'observed unpaired completed normal-profile CI runs with different source/profile/package/cache/image/load; no causal savings estimate',
    'prior_receipt':{'path':str(PRIOR_DIR/'receipt.json'),'sha256':sha(prior_raw),'run_id':prior['run_id'],'pr_head':prior['qualified_pr_head']},
    'controlled':False,
    'mac_runner_minutes':compare(prior['totals']['mac_runner_minutes'],record['totals']['mac_runner_minutes']),
    'mac_critical_path_seconds':compare(prior['totals']['mac_dependency_critical_path_excluding_interjob_gaps_seconds'],mac_critical),
    'native_all_jobs_seconds':compare(prior['totals']['native_collection_all_jobs_seconds'],record['totals']['native_collection_all_jobs_seconds']),
    'execution_summary_sum_seconds':compare(prior['totals']['harness_execution_reported_seconds'],record['totals']['harness_execution_reported_seconds']),
    'execution_attempt_sum_seconds':compare(prior['totals']['harness_execution_attempt_sum_seconds'],record['totals']['harness_execution_attempt_sum_seconds']),
    'artifact_archive_bytes':compare(prior['artifact']['archive_bytes'],export['archive_bytes']),
    'artifact_payload_bytes':compare(prior['artifact']['payload_bytes'],export['payload_bytes']),
    'artifact_entries':compare(prior['artifact']['entries'],export['entries']),
    'discovery_identities':compare(prior['discovery']['identities'],discovery_count),
    'selected_selections':compare(prior['discovery']['normal_selected_selections'],677),
    'groups':compare(prior['discovery']['groups'],170),
    'producer_identity_differences':{key:{'pr40':prior['artifact']['identity'][key],'slim_pr41':value}
        for key,value in export['identity'].items() if prior['artifact']['identity'][key] != value},
    'jobs':{}}
for role in ROLE_IDS:
    before,after = prior['jobs'][role],record['jobs'][role]
    comparison['jobs'][role] = {'active_job_seconds':compare(before['active_job_seconds'],after['active_job_seconds']),
        'phases':{key:compare(before['phases'][key],value) for key,value in after['phases'].items()
                  if isinstance(value,(int,float)) and not isinstance(value,bool) and key in before['phases']},
        'swift_testing_reported_tests':compare(before['result_evidence']['swift_testing_reported_test_count'],after['result_evidence']['swift_testing_reported_test_count']),
        'xctest_selected':compare(before['result_evidence']['xctest_selected_cases'],after['result_evidence']['xctest_selected_cases']),
        'xctest_skipped':compare(before['result_evidence']['xctest_skipped_cases'],after['result_evidence']['xctest_skipped_cases']),
        'swift_testing_explicit_skip_records':compare(sum(x['framework']=='Swift Testing' for x in before['result_evidence']['skip_records']),sum(x['framework']=='Swift Testing' for x in after['result_evidence']['skip_records']))}

assert all(item['data']['source_revision'] == export['identity']['source_revision']
           for role in ROLE_IDS for item in parsed[role]['events'])
old_producer_log = Path(prior['jobs']['producer']['log']['path'])
old_log_bytes = old_producer_log.read_bytes()
assert len(old_log_bytes) < 32*1024**2
assert sha(old_log_bytes) == prior['jobs']['producer']['log']['sha256']
old_discoveries = []
for line in old_log_bytes.decode().splitlines():
    _,_,message = line.partition(' ')
    if message.startswith('Swift test evidence: '):
        value = json.loads(message.removeprefix('Swift test evidence: '))
        if value['event'] == 'discovery': old_discoveries.append(value)
assert len(old_discoveries) == 1
old_ids = old_discoveries[0]['test_ids']
assert len(old_ids) == prior['discovery']['identities'] and digest_names(old_ids) == prior['discovery']['sha256']
old_selected = {name for role in ('shard0','shard1') for group in prior['jobs'][role]['phases']['groups'] for name in group}
new_selected = selected_sets['shard0'] | selected_sets['shard1']
comparison['discovery_identity_delta'] = {
    'prior_log_sha256':sha(old_log_bytes), 'prior_discovery_sha256':digest_names(old_ids),
    'shared_count':len(set(old_ids) & set(discovery['test_ids'])),
    'removed_ids':sorted(set(old_ids) - set(discovery['test_ids'])),
    'added_ids':sorted(set(discovery['test_ids']) - set(old_ids))}
comparison['selected_identity_delta'] = {
    'shared_count':len(old_selected & new_selected),
    'removed_ids':sorted(old_selected - new_selected), 'added_ids':sorted(new_selected - old_selected)}
comparison['test_count_note'] = 'Identity set differences describe these two checked-in discovery/profile outputs; they are not an independent judgment about retained behavior coverage or source deletion counts.'

record['pr40_comparison'] = comparison

receipt = DEST/'receipt.json'
receipt.write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
assert receipt.stat().st_size < 4 * 1024**2
(DEST/'receipt.sha256').write_text(sha(receipt.read_bytes()) + '  receipt.json\n')
print(json.dumps({'receipt':str(receipt), 'sha256':sha(receipt.read_bytes()), 'bytes':receipt.stat().st_size,
    'mac_runner_minutes':mac_seconds/60, 'mac_critical_path_seconds':mac_critical,
    'workflow_critical_path_seconds':ci_critical, 'groups':170, 'attempt1_mac_success':True, 'all_nine_success_from_root_receipt':True}))

# Human-readable companion: the receipt retains exact unrounded values.
jobs = record['jobs']
def cell(value):
    return '—' if value is None else f'{value:.3f}'
def phase(key):
    return [jobs[r]['phases'].get(key) for r in ('producer','shard0','shard1')]
rows = [
    ('Active job duration, API (1s resolution)',[jobs[r]['active_job_seconds'] for r in ('producer','shard0','shard1')]),
    ('Swift internal Build complete timer',phase('compile_swift_reported_seconds')),
    ('Harness test-product build, reported to 0.1s',phase('compile_harness_reported_seconds')),
    ('Native host precheck',[jobs['producer']['phases']['native_preflight_host_seconds'],jobs['shard0']['phases']['native_host_seconds'],jobs['shard1']['phases']['native_host_seconds']]),
    ('Native selected-tool preflight closure',phase('native_preflight_closure_seconds')),
    ('Native postbuild host recollection',phase('native_postbuild_host_seconds')),
    ('Native postbuild / staged closure',[jobs['producer']['phases']['native_postbuild_closure_seconds'],jobs['shard0']['phases']['native_closure_seconds'],jobs['shard1']['phases']['native_closure_seconds']]),
    ('Export whole .build archive',phase('export_seconds')),
    ('Build-artifact upload action step',[jobs['producer']['phases']['upload_step']['seconds'],None,None]),
    ('Build-artifact download action step',[None,jobs['shard0']['phases']['download_step']['seconds'],jobs['shard1']['phases']['download_step']['seconds']]),
    ('Inclusive restore (contains native host + staged closure)',phase('restore_inclusive_seconds')),
    ('Restore residual after subtracting native (not extraction alone)',phase('restore_integrity_extraction_install_bookkeeping_residual_seconds')),
    ('Discovery, reported to 0.1s',phase('discovery_harness_reported_seconds')),
    ('Execution including restored-build cleanup, reported to 0.1s',phase('execution_harness_reported_seconds')),
    ('Successful group attempt timer sum',phase('attempt_execution_sum_seconds')),
    ('Harness total, reported to 0.1s',phase('harness_total_reported_seconds')),
    ('Transfer-directory cleanup step, API (coarse)',[jobs[r]['cleanup']['transfer_step']['seconds'] for r in ('producer','shard0','shard1')]),
]
table = '\n'.join(['| Phase, seconds | Producer | Shard 0 | Shard 1 |','| --- | ---: | ---: | ---: |']+
    ['| '+name+' | '+' | '.join(cell(v) for v in values)+' |' for name,values in rows])
comparisons = [('Mac runner-minutes','mac_runner_minutes'),('Mac dependency path, seconds','mac_critical_path_seconds'),
    ('Summed harness execution, seconds','execution_summary_sum_seconds'),('Archive bytes','artifact_archive_bytes'),
    ('Whole-build payload bytes','artifact_payload_bytes'),('Discovered identities','discovery_identities'),
    ('Normal selected selectors','selected_selections'),('First-pass groups','groups')]
comparison_rows = ['| Observation | PR40 | Slim PR41 | Slim minus PR40 |','| --- | ---: | ---: | ---: |']
for label,key in comparisons:
    v = comparison[key]
    if key.endswith('_bytes'):
        # Bytes are always units, never abbreviated as count-like B/M values.
        fmt = lambda x:f'{x/1e9:.6f} GB'
    else:
        fmt = lambda x:f'{x:.6f}'.rstrip('0').rstrip('.')
    comparison_rows.append('| '+label+' | '+fmt(v['pr40'])+' | '+fmt(v['slim_pr41'])+' | '+fmt(v['slim_minus_pr40'])+' |')
comparison_table = '\n'.join(comparison_rows)
receipt_hash = sha(receipt.read_bytes())
report = f"""# Slim product completed macOS evidence — run {RUN}, original attempt 1

Authority effect: none. [PR41](https://github.com/Jones-Systems/CodexBar/pull/41) head `{HEAD}` passed its original producer and both shards. This report binds original job IDs `121147664261`, `121150862828`, `121150862820`; attempt-2 inherited success records are not new Mac execution. The root-supplied completed retry receipt establishes all nine checks successful at this head after only musl was rerun. This lane fetched no live retry status and made no source/index/ref/remote mutation.

The three Mac jobs total **2,400 seconds / 40.000000 runner-minutes**: producer **953s**, shard 0 **820s**, shard 1 **627s**. Queue-excluded producer → longer shard is **1,773s / 29m33s**. The Mac observed span is **29m36s**, including interjob gaps. Mac execution spans **2026-10-25 06:48:40 EDT–07:18:16 EDT**. Active job intervals are not billing-rounded or macOS credit multipliers.

## Phase measurements

{table}

Rows overlap and must not be added. Worker restore includes native host plus staged closure; its **19.007057s / 13.881289s** nonnative residual includes integrity, extraction, installation and bookkeeping, not separately measured extraction. Swift internal **663.86s** and harness **672.3s** build timers have different boundaries. Summary timers are rounded to 0.1s; table padding adds no precision. Total native collection is **148.903973s / 2.481733 runner-minutes**, including both producer passes.

Upload blob log interval is **11.436810s** within a **14s** action step; download action/log intervals are **94s / 92.800433s** and **57s / 56.021207s**. These are action transfer/processing intervals, not isolated network speed tests. Producer cache restore is **32s**, locale/Swift-format step **61s**, post-cache save **23s**. Full step evidence remains in the receipt, so setup, cleanup, cache and synthetic-capture overhead stays included in total job time.

## Actual handoff, identities and tests

Exactly one producer command is `swift build --build-tests`. Both workers have **0.0s test-product build**, no build command or `Build complete!` marker, and `--skip-build` on discovery and every group; all group commands retain `--no-parallel`. This proves zero worker test-product builds, without claiming SwiftPM never parses/compiles package metadata. Both synthetic fixture wrappers and existing isolated group execution are retained in source-bound evidence.

Producer preflight is complete (**61 images / 6,238 edges**). Producer postbuild and both independently recomputed staged closures match at **85 images / 9,566 edges**, 645 misses, 844 hits and 51 process contexts. Both workers emit `status=verified`, `mode=complete-fingerprint`, with complete host prechecks before restore and successful staged verification before discovery. All producer/worker identity fields match exactly: same run/attempt/source/profile/package/lock/workflow/workspace/toolchain/architecture and image **`20261021.0445.8`**. No exact-image fallback occurred. Native/artifact helper source hashes equal PR40's; this run does not add a different-image proof, which PR40 already demonstrated.

The jobs API binds PR head `{HEAD}`; actual GitHub PR merge checkout/artifact revision is **`2890af4f9bbe6e7d7c03d524c43ade5b33a07ac1`**. The artifact identity and every evidence event agree on that merge revision. The synthetic merge object is unavailable locally, so helper hashes bind exact PR-head source, without claiming an independently compared merge tree. Package and profile source hashes independently match artifact identity. Toolchain ID `{export['identity']['toolchain_id']}`. The receipt retains every identity field and all source/artifact hashes.

All three complete discovery ID arrays match exactly: **6,675 unique IDs**, SHA256 **`{discovery['sha256']}`**, independently recomputed. Normal execution partitions **677 selectors** disjointly: **340 / 337**, with selection digests **`ea7512d1504588ffad53a96e01553d1dc721f020ef63faed537eee1ed7ed4e78`** and **`133dee3c1da8247e020c039c3456a6f18290835a4bce119982b103dd3f71ec08`**. The full discovery IDs and every selection/group are retained. All **85 + 85 = 170 groups** match attempted selectors and pass first attempt with exit 0: **zero failed attempts, retries, recovered groups or timeouts**. All 170 Swift Testing summaries pass, with no zero-test group summary.

Swift Testing reports **3,368 / 3,188 tests** (6,556 total) under its parameter/skip reporting semantics; these are not a unique executed-ID count. There are **five explicit Swift Testing skips (1 / 4)**, including opt-in proof/live and race cases. XCTest reports **66 / 19 selected**, **13 / 6 skipped**, and zero failures; individual records cross-check all **19 XCTest skips**. The receipt preserves every one of the **24 explicit skip records**. Skipped native UI/live proofs remain unproved. Normal-profile hosted qualification does not prove scheduled/full/manual execution or installed app behavior.

## Artifact, cleanup and qualification bounds

Compressed whole-build archive **882,396,385 bytes (882.40 MB)**; expanded `.build` payload **2,955,657,694 bytes (2.96 GB)**, **18,280 entries**. Outer upload ZIP **889,071,562 bytes**, artifact ID **`12596605660`**. These are build/cache handoff sizes, not app-bundle or clean binary sizes. Archive SHA256 **`{export['archive_sha256']}`**; required manifest SHA256 **`{export['manifest_sha256']}`**; outer ZIP SHA256 **`{record['artifact_upload_outer_zip']['sha256']}`**. Both workers' restored archive/payload and expected manifest agree. No GB artifact or raw native fingerprint was downloaded for this report; successful source-bound native verification events supply the equality proof.

All three fixture wrappers explicitly verify scratch absence; all transfer cleanup steps succeed (**0s / 0s / 1s**, coarse API resolution). Worker restored-build deletion/absence checks run in the unchanged successful source-bound `finally` path, not an independent remote disk inspection. Execution/total includes that cleanup. Last-attempt-to-summary intervals **2.045841s / 1.451750s** are cleanup/bookkeeping upper bounds; fixture-wrapper tails **10.364268s / 0.224665s / 0.261201s** are combined intervals, not isolated deletion measurements. Existing artifact retention remains one day.

Attempt 1 had only a **pre-compilation musl SDK installer Signal11** failure (root diagnosis); its aggregate correctly failed. Its queue-excluded original workflow DAG is **1,795s / 29m55s** (`changes` 15s + Mac path 1,773s + failed aggregate 7s); observed span **1,804s / 30m04s**. That DAG timing is not all-required-green latency. Root's completed attempt-2 receipt supplies a **233s** targeted musl retry and **5s** successful aggregate; inherited Mac records have exactly the original timestamps and are excluded from new work. First attempt's first active job to final successful aggregate is **2,109s / 35m09s**, including queue/manual recovery gaps, not push-to-green. The completed Mac branch plus changes and final aggregate contributes an active lower bound **1,793s / 29m53s**; a single retry-inclusive queue-excluded workflow critical path is not claimed.

Every Mac job exceeds the repository's **390s** target. One run proves no median/p90. The root owns final full-head qualification and integration; this child has no watcher or merge/install role.

## Observed comparison to qualified PR40, unpaired

Reference [PR40 run 40148474449](https://github.com/Jones-Systems/CodexBar/actions/runs/40148474449), head `951c99a96b052e1a70898e75330554403bb643b3`, uses the existing receipt SHA256 `88536d840604e4a00438c4f037a3c7556ecf1aa9ecb2dd68ac302d2e2c0daa1a`.

{comparison_table}

Observed Mac work is **1.266667 runner-minutes lower (3.07%)**; the Mac critical path is **67s longer (3.93%)**. Producer is **63s longer**, and the longer worker **4s longer**; the longest worker changes from shard 1 to shard 0. Producer build is **49.8s longer by harness / 46.84s longer internally**. Summed harness execution is **165.2s lower (13.21%)**. Individual shard assignments change, so per-shard speed is not a paired retained-test benchmark.

Archive/payload are **209.06 MB / 809.13 MB smaller (19.15% / 21.49%)**, subject to whole-build/cache composition. These do not measure product/app size. Discovery has **763 removed + 80 added IDs**, net **683 fewer**; normal selectors **25 removed + 5 added**, net **20 fewer**. Exact set differences are in the receipt. Identity deltas are checked-in discovery/profile output comparisons, not independent coverage or source-deletion judgments.

**No causal savings or cold-build claim.** Both producers restored different prior-source prefix caches, not an exact-source warm hit or cold build. PR40 restored a source ending `a3adc5390ccbcd9903b850bb0cf6edb3873ca3c6`; slim restored `82ec5f567082ad918dde872cea4060b6c10645d4`, then saved the merge-source key. Profile/Package/source and producer image differ; runner load and downloads vary. Toolchain and lock identity match, but these runs are unpaired. Long-term cache effectiveness, controlled cold compilation and actual app-size comparison remain open evidence gaps for root synthesis.

## Durable receipt and scope

[Receipt](receipt.json), SHA256 **`{receipt_hash}`**; [checksum](receipt.sha256); [offline derivation](derive_receipt.py); [original attempt-1 jobs/steps](completed-attempt1-jobs.json); [bounded read ledger](read-ledger.json); [root completed qualification receipt](root-green-attempt2.json). Raw exact Mac logs are retained only in this owned evidence directory and SHA-bound in the receipt. All times displayed here use America/New_York; machine records retain UTC. Two initial CLI reads failed before capture (one confirmed terminal-escape output guard); corrected bounded data-only reads are recorded, without CI status polling.

Only this untracked task directory changed. PR40 source remains held at qualified `951c99a`, with an empty index. Nine residual paths, frozen patches and existing 05:00 America/New_York (EDT/EST) schedule remain exact. No test/build/native execution, artifact download, source/index/ref/remote/host mutation, campaign, agent/review, watcher, merge or install was started.
"""
(DEST/'report.md').write_text(report)
print(json.dumps({'report':str(DEST/'report.md'),'sha256':sha((DEST/'report.md').read_bytes()),'bytes':len(report.encode())}))
