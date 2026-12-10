# SPDX-License-Identifier: GPL-3.0-or-later

import json
import os
import site
import subprocess
import sys
import uuid
from pathlib import Path

import pytest

from kitsune import tags_store
from kitsune.storage import episode_index, pending_queue, watch_positions

REPO_ROOT = Path(__file__).parent.parent
QUEUE_FIXTURE = REPO_ROOT / 'tests' / 'fixtures' / 'contract' / 'sync' / 'pending_ops_v1.json'


@pytest.fixture
def contract_driver():
    configured = os.environ.get('KITSUNE_VALA_CONTRACT_DRIVER')
    if configured:
        return Path(configured)
    candidate = REPO_ROOT / '_build-vala-native' / 'tests' / 'vala' / 'vala-contract-driver'
    if not candidate.is_file():
        pytest.skip('Vala contract driver is not built')
    return candidate


@pytest.fixture
def profile(tmp_path, monkeypatch):
    directory = tmp_path / 'profile'
    directory.mkdir()
    monkeypatch.setattr(watch_positions, '_POSITIONS_FILE', directory / 'watch_positions.json')
    monkeypatch.setattr(watch_positions, '_cache', None)
    monkeypatch.setattr(watch_positions, '_cache_path', None)
    monkeypatch.setattr(tags_store, '_TAGS_FILE', directory / 'tags.json')
    monkeypatch.setattr(tags_store, '_cache', None)
    monkeypatch.setattr(tags_store, '_cache_path', None)
    monkeypatch.setattr(episode_index, '_INDEX_FILE', directory / 'episode_index.json')
    monkeypatch.setattr(episode_index, '_cache', None)
    return directory


@pytest.fixture
def sentinels(profile, tmp_path):
    contents = {
        'settings.ini': b'[sentinel]\nvalue=unchanged\n',
        'unrelated.json': b'{"do_not_touch":[1,2,3]}\n',
    }
    for name, data in contents.items():
        (profile / name).write_bytes(data)
    # Release/poster cache lives outside the data profile; clear-synced must
    # never reach it. run_driver points XDG_CACHE_HOME at tmp_path/xdg-cache.
    cache_file = tmp_path / 'xdg-cache' / 'profile' / 'releases' / '42.json'
    cache_file.parent.mkdir(parents=True, exist_ok=True)
    cache_bytes = b'{"id":42,"cached":"sentinel"}\n'
    cache_file.write_bytes(cache_bytes)
    contents['../xdg-cache/profile/releases/42.json'] = cache_bytes
    return contents


def run_driver(contract_driver, command, profile, tmp_path, check=True, extra_args=()):
    env = os.environ.copy()
    env.update({
        'HOME': str(tmp_path / 'home'),
        'XDG_DATA_HOME': str(tmp_path / 'xdg-data'),
        'XDG_CACHE_HOME': str(tmp_path / 'xdg-cache'),
        'XDG_CONFIG_HOME': str(tmp_path / 'xdg-config'),
        'GSETTINGS_BACKEND': 'memory',
    })
    # SessionManager needs the current schema (last-user-id); the build tree
    # next to the driver ships a freshly compiled copy.
    schema_dir = contract_driver.parent / 'gschemas.compiled'
    if schema_dir.is_file():
        env['GSETTINGS_SCHEMA_DIR'] = str(contract_driver.parent)
    result = subprocess.run(
        [str(contract_driver), command, str(profile), *extra_args],
        check=False, capture_output=True, text=True, timeout=10, env=env,
    )
    if check and result.returncode != 0:
        raise AssertionError(
            f'contract driver failed: {result.returncode}\n'
            f'stdout: {result.stdout}\nstderr: {result.stderr}')
    return result


def inspect(contract_driver, profile, tmp_path):
    return json.loads(run_driver(contract_driver, 'inspect', profile, tmp_path).stdout)


def assert_sentinels(profile, sentinels):
    for name, expected in sentinels.items():
        assert (profile / name).read_bytes() == expected, name


@pytest.fixture(scope='session')
def python_100_source(tmp_path_factory):
    # The local 1.0.0 tag is extracted with git archive: no network access,
    # no install mutation.
    archive = subprocess.run(
        ['git', '-C', str(REPO_ROOT), 'archive', '--format=tar', '1.0.0'],
        check=True, capture_output=True)
    dest = tmp_path_factory.mktemp('kitsune-1.0.0-sync')
    subprocess.run(['tar', '-xf', '-', '-C', str(dest)], input=archive.stdout, check=True)
    assert (dest / 'src' / 'kitsune' / 'storage' / 'pending_queue.py').is_file()
    assert (dest / 'src' / 'kitsune' / 'auth' / 'session.py').is_file()
    return dest


def run_python_100(python_100_source, profile, tmp_path, code):
    # Python 1.0.0 computes module-level paths at import time, so the env must
    # be set before the process starts. XDG_DATA_HOME/kitsune is a symlink to
    # the shared profile directory.
    xdg_data = tmp_path / 'xdg-data-100'
    xdg_data.mkdir(exist_ok=True)
    link = xdg_data / 'kitsune'
    if not link.exists():
        link.symlink_to(profile, target_is_directory=True)
    env = os.environ.copy()
    env.update({
        'HOME': str(tmp_path / 'home-100'),
        'XDG_DATA_HOME': str(xdg_data),
        'XDG_CACHE_HOME': str(tmp_path / 'xdg-cache-100'),
        'XDG_CONFIG_HOME': str(tmp_path / 'xdg-config-100'),
        'PYTHONPATH': os.pathsep.join([
            str(python_100_source / 'src'),
            # The isolated HOME hides the user-site keyring install that the
            # frozen auth.token_store imports; keep the host pip dep visible.
            site.getusersitepackages(),
        ]),
        'GSETTINGS_BACKEND': 'memory',
        'KITSUNE_SYNC_FIXTURE': str(QUEUE_FIXTURE),
    })
    result = subprocess.run(
        [sys.executable, '-c',
         'import builtins, gettext\nbuiltins._ = gettext.gettext\n' + code],
        check=False, capture_output=True, text=True, timeout=30, env=env)
    if result.returncode != 0:
        raise AssertionError(f'Python 1.0.0 leg failed:\n{result.stdout}\n{result.stderr}')
    return result.stdout


def fixture_ops():
    return json.loads(QUEUE_FIXTURE.read_text())['ops']


def coalesced_queue_ops():
    """Fixture queue after the driver's mutate-queue sequence.

    save_timecode coalesces in place (payload replaced, retry state reset,
    id/created_at kept), add_favorite cancels the pending remove_favorite,
    the duplicate add_collection is dropped, and a new remove_collection is
    appended. The unknown future_operation stays untouched in FIFO position.
    """
    seeds = fixture_ops()
    updated_timecode = dict(seeds[0])
    updated_timecode['payload'] = {
        'episode_id': 'episode-42-1', 'time': 240.25, 'is_watched': False}
    updated_timecode['attempt_count'] = 0
    updated_timecode['next_retry_at'] = 0.0
    updated_timecode['last_error'] = None
    return [updated_timecode, seeds[1], seeds[3]]


def assert_new_operation(operation, kind, release_id, payload):
    uuid.UUID(operation['id'])
    assert operation['created_at'] > 0
    assert {key: value for key, value in operation.items()
            if key not in ('id', 'created_at')} == {
        'op': kind,
        'release_id': release_id,
        'user_id': 7,
        'payload': payload,
        'attempt_count': 0,
        'next_retry_at': 0.0,
        'last_error': None,
    }


def write_timecode_fixture(tmp_path):
    fixture = tmp_path / 'server-timecodes.json'
    fixture.write_text(json.dumps([
        # Raw server partial: must survive without local rounding.
        {'episode_id': 'episode-42-3', 'time': 123.456789,
         'is_watched': False, 'updated_at': 1700000500.25},
        # Watched maps to -1 regardless of the wire time.
        {'episode_id': 'episode-42-2', 'time': 0.0,
         'is_watched': True, 'updated_at': 1700000500.5},
        # Older than the local write (1700000200.75): local wins.
        {'episode_id': 'episode-42-1', 'time': 999.0,
         'is_watched': False, 'updated_at': 1700000100.0},
        # No local entry and no index mapping.
        {'episode_id': 'episode-unknown', 'time': 10.0,
         'is_watched': False, 'updated_at': 1700000500.75},
    ]))
    return fixture


def test_python_vala_python_sync_roundtrip(
    contract_driver, profile, sentinels, tmp_path, python_100_source, monkeypatch
):
    # Leg 1: frozen Python 1.0.0 seeds custom tag, synced memberships,
    # positions, the fixture queue (known + future_operation extra payload
    # fields), device ID and the push watermark through production APIs.
    device_id = run_python_100(python_100_source, profile, tmp_path, '''
import json, os, time
time.time = lambda: 1700000200.75
from kitsune import tags_store
from kitsune.storage import watch_positions, episode_index, pending_queue
from kitsune.auth.session import SessionManager
tags_store.toggle_favorite(42)
tags_store.add_release("watching", 42)
tag = tags_store.create_tag("Legacy tag", "emoji", "\\U0001F98A")
tags_store.add_release(tag["id"], 42)
watch_positions.set_last_push_at(1700000100.25)
watch_positions.save_position(42, 1.0, 120.5, "episode-42-1")
watch_positions.mark_completed(42, 2.0, "episode-42-2")
episode_index.add_from_release_data(42, {"episodes": [
    {"id": "episode-42-1", "ordinal": 1.0},
    {"id": "episode-42-2", "ordinal": 2.0},
    {"id": "episode-42-3", "ordinal": 3.0}]})
seeds = json.load(open(os.environ["KITSUNE_SYNC_FIXTURE"]))["ops"]
queue = pending_queue.PendingQueue.load()
for seed in seeds:
    queue.enqueue(seed["op"], seed["release_id"], seed["user_id"], seed["payload"])
for operation, seed in zip(queue.peek_ready(1e12), seeds):
    operation.id = seed["id"]
    operation.created_at = seed["created_at"]
    operation.attempt_count = seed["attempt_count"]
    operation.next_retry_at = seed["next_retry_at"]
    operation.last_error = seed["last_error"]
queue._save()
print(SessionManager._load_or_create_device_id())
''').strip()
    uuid.UUID(device_id)
    assert watch_positions.get_position(42, 1.0) == 120.5
    assert watch_positions.get_position(42, 2.0) == -1

    # Leg 2: Vala reads the same device ID through SessionManager (fake token
    # store, unreachable loopback transport) and never rewrites the file.
    first = run_driver(contract_driver, 'device-id', profile, tmp_path).stdout.strip()
    second = run_driver(contract_driver, 'device-id', profile, tmp_path).stdout.strip()
    assert first == second == device_id
    assert (profile / 'device_id').read_bytes() == device_id.encode()

    seeded = inspect(contract_driver, profile, tmp_path)
    assert seeded['queue']['status'] == 'ready'
    assert seeded['queue']['data'] == {'version': 1, 'ops': fixture_ops()}

    # Leg 3: Vala mutates/coalesces known operations via PendingQueue only.
    run_driver(contract_driver, 'mutate-queue', profile, tmp_path)
    mutated = inspect(contract_driver, profile, tmp_path)['queue']['data']['ops']
    assert len(mutated) == 4
    assert mutated[:3] == coalesced_queue_ops()
    assert_new_operation(mutated[3], 'remove_collection', 46, {'collection_type': 'planned'})

    # Leg 4: Vala applies raw/watched server timecodes (offline fixture).
    summary = json.loads(run_driver(
        contract_driver, 'apply-server-timecodes', profile, tmp_path,
        extra_args=[str(write_timecode_fixture(tmp_path))]).stdout)
    assert summary == {'applied': 2, 'skipped': 1, 'unmapped': 1, 'blocked': 0}
    applied = inspect(contract_driver, profile, tmp_path)['positions']['data']
    assert applied['entries']['42_3.0'] == {
        'pos': 123.456789, 'episode_id': 'episode-42-3', 'updated_at': 1700000500.25}
    assert applied['entries']['42_2.0'] == {
        'pos': -1, 'episode_id': 'episode-42-2', 'updated_at': 1700000500.5}
    assert applied['entries']['42_1.0'] == {
        'pos': 120.5, 'episode_id': 'episode-42-1', 'updated_at': 1700000200.75}
    assert applied['last_push_at'] == 1700000500.5

    # Leg 5: host Python reads exact queue op strings/payload/user/timestamps
    # and the raw server partial, then writes a new op and position.
    watch_positions._cache = None
    watch_positions._cache_path = None
    queue = pending_queue.PendingQueue.load(profile / 'pending_ops.json')
    operations = queue.peek_ready(1e12)
    assert len(operations) == 4
    for operation, expected in zip(operations[:3], coalesced_queue_ops()):
        assert operation.id == expected['id']
        assert operation.op == expected['op']
        assert operation.release_id == expected['release_id']
        assert operation.user_id == expected['user_id']
        assert operation.payload == expected['payload']
        assert operation.created_at == expected['created_at']
        assert operation.attempt_count == expected['attempt_count']
        assert operation.next_retry_at == expected['next_retry_at']
        assert operation.last_error == expected['last_error']
    assert operations[1].payload == fixture_ops()[1]['payload']
    assert watch_positions.get_position(42, 3.0) == 123.456789
    assert watch_positions.get_position(42, 2.0) == -1
    assert watch_positions.get_position(42, 1.0) == 120.5

    monkeypatch.setattr(watch_positions.time, 'time', lambda: 1700000600.75)
    watch_positions.save_position(42, 4.0, 300.05, 'episode-42-4')
    new_op_id = queue.enqueue(pending_queue.OP_ADD_FAVORITE, 50, 7, {})

    # Leg 6: Vala reads the Python writes; the unknown op keeps its FIFO slot.
    restored = inspect(contract_driver, profile, tmp_path)
    restored_ops = restored['queue']['data']['ops']
    assert [operation['id'] for operation in restored_ops[:3]] == [
        'op-save-timecode-1', 'op-future-1', 'op-add-collection-1']
    assert restored_ops[1]['payload'] == fixture_ops()[1]['payload']
    assert restored_ops[4]['id'] == new_op_id
    assert restored_ops[4]['op'] == 'add_favorite'
    assert restored['positions']['data']['entries']['42_4.0'] == {
        'pos': 300.1, 'episode_id': 'episode-42-4', 'updated_at': 1700000600.75}

    # Leg 7: the frozen release reads everything and writes back; its
    # remove_favorite cancels the pending add_favorite through coalescing.
    output = run_python_100(python_100_source, profile, tmp_path, '''
import json
from kitsune.storage import watch_positions, pending_queue
from kitsune.auth.session import SessionManager
queue = pending_queue.PendingQueue.load()
operations = queue.peek_ready(1e12)
assert [operation.id for operation in operations[:3]] == [
    "op-save-timecode-1", "op-future-1", "op-add-collection-1"]
assert operations[1].op == "future_operation"
assert operations[1].payload == json.loads(''' + json.dumps(json.dumps(fixture_ops()[1]['payload'])) + ''')
assert operations[1].user_id == 7
assert operations[1].created_at == 1700000001.5
assert watch_positions.get_position(42, 3.0) == 123.456789
assert watch_positions.get_position(42, 2.0) == -1
assert watch_positions.get_position(42, 4.0) == 300.1
assert SessionManager._load_or_create_device_id() == ''' + json.dumps(device_id) + '''
queue.enqueue("remove_favorite", 50, 7, {})
watch_positions.mark_completed(42, 4.0, "episode-42-4")
print(json.dumps({"size": queue.size()}))
''')
    assert json.loads(output) == {'size': 4}

    final = inspect(contract_driver, profile, tmp_path)
    final_ops = final['queue']['data']['ops']
    assert len(final_ops) == 4
    assert all(operation['release_id'] != 50 for operation in final_ops)
    assert final_ops[1]['op'] == 'future_operation'
    assert final_ops[1]['payload'] == fixture_ops()[1]['payload']
    assert final['positions']['data']['entries']['42_4.0']['pos'] == -1
    assert (profile / 'device_id').read_bytes() == device_id.encode()
    assert_sentinels(profile, sentinels)


@pytest.mark.parametrize(
    ('store_name', 'command', 'filename', 'contents'),
    [
        ('queue', 'mutate-queue', 'pending_ops.json', '{"version":99,"ops":[]}\n'),
        ('positions', 'apply-server-timecodes', 'watch_positions.json',
         '{"version":99,"entries":{}}\n'),
    ],
)
def test_unknown_version_sync_stores_are_rejected(
    contract_driver, profile, sentinels, tmp_path, store_name, command, filename, contents
):
    target = profile / filename
    target.write_text(contents)
    extra_args = [str(write_timecode_fixture(tmp_path))] if command == 'apply-server-timecodes' else []

    state = inspect(contract_driver, profile, tmp_path)[store_name]
    assert state['status'] == 'unknown-version'
    assert state['can_write'] is False
    assert state['sync_blocked'] is True
    assert state['data'] is None

    rejected = run_driver(contract_driver, command, profile, tmp_path,
                          check=False, extra_args=extra_args)
    assert rejected.returncode != 0
    assert target.read_bytes() == contents.encode()
    assert list(profile.glob(f'{filename}.corrupt-*')) == []
    if store_name == 'queue':
        # Unknown version is not corruption: explicit recovery must refuse too.
        refused = run_driver(contract_driver, 'recover-queue', profile, tmp_path, check=False)
        assert refused.returncode != 0
        assert target.read_bytes() == contents.encode()
        assert list(profile.glob(f'{filename}.corrupt-*')) == []
    assert_sentinels(profile, sentinels)


def test_corrupt_queue_explicit_recovery_and_reuse(
    contract_driver, profile, sentinels, tmp_path, python_100_source
):
    target = profile / 'pending_ops.json'
    corrupt = b'{broken json\n'
    target.write_bytes(corrupt)

    first = inspect(contract_driver, profile, tmp_path)['queue']
    assert first['status'] == 'corrupt'
    assert first['sync_blocked'] is True
    assert not target.exists()
    quarantined = list(profile.glob('pending_ops.json.corrupt-*'))
    assert len(quarantined) == 1
    assert quarantined[0].read_bytes() == corrupt

    # Ordinary mutation stays rejected until explicit recovery.
    rejected = run_driver(contract_driver, 'mutate-queue', profile, tmp_path, check=False)
    assert rejected.returncode != 0
    assert not target.exists()
    assert list(profile.glob('pending_ops.json.corrupt-*')) == quarantined

    run_driver(contract_driver, 'recover-queue', profile, tmp_path)
    recovered = inspect(contract_driver, profile, tmp_path)['queue']
    assert recovered['status'] == 'ready'
    assert recovered['can_write'] is True
    assert recovered['sync_blocked'] is False
    assert recovered['data'] == {'version': 1, 'ops': []}
    assert list(profile.glob('pending_ops.json.corrupt-*')) == quarantined

    # The frozen Python release loads the recovered v1 empty queue.
    output = run_python_100(python_100_source, profile, tmp_path, '''
from kitsune.storage import pending_queue
queue = pending_queue.PendingQueue.load()
assert queue.size() == 0
queue.enqueue("add_favorite", 42, 7, {})
print(queue.size())
''')
    assert output.strip() == '1'

    # The queue is usable again after recovery (driver recreates PendingQueue
    # after recover_empty before reuse).
    run_driver(contract_driver, 'mutate-queue', profile, tmp_path)
    final = inspect(contract_driver, profile, tmp_path)['queue']['data']['ops']
    assert len(final) == 5
    assert final[0]['op'] == 'add_favorite' and final[0]['release_id'] == 42
    assert list(profile.glob('pending_ops.json.corrupt-*')) == quarantined
    assert_sentinels(profile, sentinels)


def test_clear_synced_preserves_local_only_state(
    contract_driver, profile, sentinels, tmp_path, python_100_source
):
    # Seed synced + local-only state, queue ownership for two users, device ID
    # and the reindex marker through production APIs.
    run_python_100(python_100_source, profile, tmp_path, '''
from kitsune import tags_store
from kitsune.storage import watch_positions, episode_index, pending_queue
tags_store.toggle_favorite(42)
tags_store.add_release("watching", 42)
tags_store.add_release("watched", 43)
tag = tags_store.create_tag("Legacy tag", "emoji", "\\U0001F98A")
tags_store.add_release(tag["id"], 42)
tags_store.add_release(tag["id"], 43)
watch_positions.save_position(42, 1.0, 120.5, "episode-42-1")
watch_positions.mark_completed(43, 1.0, "episode-43-1")
episode_index.add_from_release_data(42, {"episodes": [{"id": "episode-42-1", "ordinal": 1.0}]})
queue = pending_queue.PendingQueue.load()
queue.enqueue("add_favorite", 42, 7, {})
queue.enqueue("future_operation", 43, 8, {"future_field": "other user"})
''')
    device_id = run_driver(contract_driver, 'device-id', profile, tmp_path).stdout.strip()
    (profile / 'reindexed_user_id').write_text('7')

    run_driver(contract_driver, 'clear-synced', profile, tmp_path)

    cleared = inspect(contract_driver, profile, tmp_path)
    assert cleared['queue']['data'] == {'version': 1, 'ops': []}
    tags = {tag['id']: tag for tag in cleared['tags']['data']['tags']}
    for tag_id in ('favorites', 'watching', 'watched', 'planned', 'postponed', 'abandoned'):
        assert tags[tag_id]['releases'] == []
    custom = [tag for tag in tags.values() if not tag['builtin']]
    assert len(custom) == 1
    assert custom[0]['name'] == 'Legacy tag'
    assert sorted(custom[0]['releases']) == [42, 43]
    assert cleared['positions']['data']['entries'] == {}
    assert cleared['index']['data']['index'] == {}
    assert not (profile / 'reindexed_user_id').exists()

    # The frozen release confirms the wipe and the surviving local-only state.
    run_python_100(python_100_source, profile, tmp_path, '''
from kitsune import tags_store
from kitsune.storage import watch_positions, episode_index, pending_queue
from kitsune.auth.session import SessionManager
assert not tags_store.is_favorited(42)
assert tags_store.get_release_ids_for_tag("watching") == []
custom = [tag for tag in tags_store.get_all_tags() if not tag["builtin"]]
assert len(custom) == 1 and sorted(custom[0]["releases"]) == [42, 43]
assert watch_positions.get_position(42, 1.0) == 0
assert episode_index.lookup("episode-42-1") is None
assert pending_queue.PendingQueue.load().size() == 0
assert SessionManager._load_or_create_device_id() == ''' + json.dumps(device_id) + '''
''')
    assert (profile / 'device_id').read_bytes() == device_id.encode()
    assert_sentinels(profile, sentinels)