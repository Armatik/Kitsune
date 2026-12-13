# SPDX-License-Identifier: GPL-3.0-or-later

"""Rollback contract: sync stores (queue/positions/device id) plus the
native player session.

No current production `kitsune` import: every Python behaviour check runs
in a subprocess against the frozen 1.0.0 archive (S14).
"""

import json
import sys
import uuid
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parent / 'vala'))

from rollback_common import (  # noqa: E402
    QUEUE_FIXTURE,
    assert_sentinels,
    rb_contract_driver,
    inspect,
    rb_profile,
    rb_python_100_source,
    run_driver,
    run_python_100,
    write_sentinels,
)


@pytest.fixture
def sentinels(rb_profile, tmp_path):
    contents = {
        'settings.ini': b'[sentinel]\nvalue=unchanged\n',
        'unrelated.json': b'{"do_not_touch":[1,2,3]}\n',
    }
    write_sentinels(rb_profile, contents)
    # Release/poster cache lives outside the data rb_profile; clear-synced must
    # never reach it. run_driver points XDG_CACHE_HOME at tmp_path/xdg-cache.
    cache_file = tmp_path / 'xdg-cache' / 'rb_profile' / 'releases' / '42.json'
    cache_file.parent.mkdir(parents=True, exist_ok=True)
    cache_bytes = b'{"id":42,"cached":"sentinel"}\n'
    cache_file.write_bytes(cache_bytes)
    contents['../xdg-cache/rb_profile/releases/42.json'] = cache_bytes
    return contents


def run_sync_driver(rb_contract_driver, command, rb_profile, tmp_path, check=True, extra_args=()):
    schema_dir = rb_contract_driver.parent
    if not schema_dir.joinpath('gschemas.compiled').is_file():
        schema_dir = None
    return run_driver(rb_contract_driver, command, rb_profile, tmp_path, check=check,
                      extra_args=extra_args, gsettings_backend='memory',
                      schema_dir=schema_dir)


def inspect_sync(rb_contract_driver, rb_profile, tmp_path):
    return json.loads(run_sync_driver(
        rb_contract_driver, 'inspect', rb_profile, tmp_path).stdout)


def run_frozen_python(rb_python_100_source, rb_profile, tmp_path, code):
    return run_python_100(rb_python_100_source, rb_profile, tmp_path, code,
                          gsettings_backend='memory')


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
    rb_contract_driver, rb_profile, sentinels, tmp_path, rb_python_100_source
):
    # Leg 1: frozen Python 1.0.0 seeds custom tag, synced memberships,
    # positions, the fixture queue (known + future_operation extra payload
    # fields), device ID and the push watermark through production APIs.
    device_id = run_frozen_python(rb_python_100_source, rb_profile, tmp_path, '''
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
    run_frozen_python(rb_python_100_source, rb_profile, tmp_path, '''
from kitsune.storage import watch_positions
assert watch_positions.get_position(42, 1.0) == 120.5
assert watch_positions.get_position(42, 2.0) == -1
''')

    # Leg 2: Vala reads the same device ID through SessionManager (fake token
    # store, unreachable loopback transport) and never rewrites the file.
    first = run_sync_driver(rb_contract_driver, 'device-id', rb_profile, tmp_path).stdout.strip()
    second = run_sync_driver(rb_contract_driver, 'device-id', rb_profile, tmp_path).stdout.strip()
    assert first == second == device_id
    assert (rb_profile / 'device_id').read_bytes() == device_id.encode()

    seeded = inspect_sync(rb_contract_driver, rb_profile, tmp_path)
    assert seeded['queue']['status'] == 'ready'
    assert seeded['queue']['data'] == {'version': 1, 'ops': fixture_ops()}

    # Leg 3: Vala mutates/coalesces known operations via PendingQueue only.
    run_sync_driver(rb_contract_driver, 'mutate-queue', rb_profile, tmp_path)
    mutated = inspect_sync(rb_contract_driver, rb_profile, tmp_path)['queue']['data']['ops']
    assert len(mutated) == 4
    assert mutated[:3] == coalesced_queue_ops()
    assert_new_operation(mutated[3], 'remove_collection', 46, {'collection_type': 'planned'})

    # Leg 4: Vala applies raw/watched server timecodes (offline fixture).
    summary = json.loads(run_sync_driver(
        rb_contract_driver, 'apply-server-timecodes', rb_profile, tmp_path,
        extra_args=[str(write_timecode_fixture(tmp_path))]).stdout)
    assert summary == {'applied': 2, 'skipped': 1, 'unmapped': 1, 'blocked': 0}
    applied = inspect_sync(rb_contract_driver, rb_profile, tmp_path)['positions']['data']
    assert applied['entries']['42_3.0'] == {
        'pos': 123.456789, 'episode_id': 'episode-42-3', 'updated_at': 1700000500.25}
    assert applied['entries']['42_2.0'] == {
        'pos': -1, 'episode_id': 'episode-42-2', 'updated_at': 1700000500.5}
    assert applied['entries']['42_1.0'] == {
        'pos': 120.5, 'episode_id': 'episode-42-1', 'updated_at': 1700000200.75}
    assert applied['last_push_at'] == 1700000500.5

    # Leg 5: frozen Python reads exact queue op strings/payload/user/timestamps
    # and the raw server partial, then writes a new op and position.
    new_op_id = run_frozen_python(rb_python_100_source, rb_profile, tmp_path, '''
import json
import time
from kitsune.storage import pending_queue, watch_positions
watch_positions._cache = None
watch_positions._cache_path = None
expected = json.loads(''' + json.dumps(json.dumps(coalesced_queue_ops())) + ''')
queue = pending_queue.PendingQueue.load()
operations = queue.peek_ready(1e12)
assert len(operations) == 4
for operation, exp in zip(operations[:3], expected):
    assert operation.id == exp["id"]
    assert operation.op == exp["op"]
    assert operation.release_id == exp["release_id"]
    assert operation.user_id == exp["user_id"]
    assert operation.payload == exp["payload"]
    assert operation.created_at == exp["created_at"]
    assert operation.attempt_count == exp["attempt_count"]
    assert operation.next_retry_at == exp["next_retry_at"]
    assert operation.last_error == exp["last_error"]
assert operations[1].payload == json.loads(''' + json.dumps(json.dumps(fixture_ops()[1]['payload'])) + ''')
assert watch_positions.get_position(42, 3.0) == 123.456789
assert watch_positions.get_position(42, 2.0) == -1
assert watch_positions.get_position(42, 1.0) == 120.5
time.time = lambda: 1700000600.75
watch_positions.save_position(42, 4.0, 300.05, "episode-42-4")
print(queue.enqueue(pending_queue.OP_ADD_FAVORITE, 50, 7, {}))
''').strip()

    # Leg 6: Vala reads the Python writes; the unknown op keeps its FIFO slot.
    restored = inspect_sync(rb_contract_driver, rb_profile, tmp_path)
    restored_ops = restored['queue']['data']['ops']
    assert [operation['id'] for operation in restored_ops[:3]] == [
        'op-save-timecode-1', 'op-future-1', 'op-add-collection-1']
    assert restored_ops[1]['payload'] == fixture_ops()[1]['payload']
    assert restored_ops[4]['id'] == new_op_id
    assert restored_ops[4]['op'] == 'add_favorite'
    assert restored_ops[4]['release_id'] == 50
    assert restored['positions']['data']['entries']['42_4.0'] == {
        'pos': 300.1, 'episode_id': 'episode-42-4', 'updated_at': 1700000600.75}

    # Leg 7: the frozen release reads everything and writes back; its
    # remove_favorite cancels the pending add_favorite through coalescing.
    output = run_frozen_python(rb_python_100_source, rb_profile, tmp_path, '''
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

    final = inspect_sync(rb_contract_driver, rb_profile, tmp_path)
    final_ops = final['queue']['data']['ops']
    assert len(final_ops) == 4
    assert all(operation['release_id'] != 50 for operation in final_ops)
    assert final_ops[1]['op'] == 'future_operation'
    assert final_ops[1]['payload'] == fixture_ops()[1]['payload']
    assert final['positions']['data']['entries']['42_4.0']['pos'] == -1
    assert (rb_profile / 'device_id').read_bytes() == device_id.encode()
    assert_sentinels(rb_profile, sentinels)


@pytest.mark.parametrize(
    ('store_name', 'command', 'filename', 'contents'),
    [
        ('queue', 'mutate-queue', 'pending_ops.json', '{"version":99,"ops":[]}\n'),
        ('positions', 'apply-server-timecodes', 'watch_positions.json',
         '{"version":99,"entries":{}}\n'),
    ],
)
def test_unknown_version_sync_stores_are_rejected(
    rb_contract_driver, rb_profile, sentinels, tmp_path, store_name, command, filename, contents
):
    target = rb_profile / filename
    target.write_text(contents)
    extra_args = [str(write_timecode_fixture(tmp_path))] if command == 'apply-server-timecodes' else []

    state = inspect_sync(rb_contract_driver, rb_profile, tmp_path)[store_name]
    assert state['status'] == 'unknown-version'
    assert state['can_write'] is False
    assert state['sync_blocked'] is True
    assert state['data'] is None

    rejected = run_sync_driver(rb_contract_driver, command, rb_profile, tmp_path,
                               check=False, extra_args=extra_args)
    assert rejected.returncode != 0
    assert target.read_bytes() == contents.encode()
    assert list(rb_profile.glob(f'{filename}.corrupt-*')) == []
    if store_name == 'queue':
        # Unknown version is not corruption: explicit recovery must refuse too.
        refused = run_sync_driver(rb_contract_driver, 'recover-queue', rb_profile,
                                  tmp_path, check=False)
        assert refused.returncode != 0
        assert target.read_bytes() == contents.encode()
        assert list(rb_profile.glob(f'{filename}.corrupt-*')) == []
    assert_sentinels(rb_profile, sentinels)


def test_corrupt_queue_explicit_recovery_and_reuse(
    rb_contract_driver, rb_profile, sentinels, tmp_path, rb_python_100_source
):
    target = rb_profile / 'pending_ops.json'
    corrupt = b'{broken json\n'
    target.write_bytes(corrupt)

    first = inspect_sync(rb_contract_driver, rb_profile, tmp_path)['queue']
    assert first['status'] == 'corrupt'
    assert first['sync_blocked'] is True
    assert not target.exists()
    quarantined = list(rb_profile.glob('pending_ops.json.corrupt-*'))
    assert len(quarantined) == 1
    assert quarantined[0].read_bytes() == corrupt

    # Ordinary mutation stays rejected until explicit recovery.
    rejected = run_sync_driver(rb_contract_driver, 'mutate-queue', rb_profile,
                               tmp_path, check=False)
    assert rejected.returncode != 0
    assert not target.exists()
    assert list(rb_profile.glob('pending_ops.json.corrupt-*')) == quarantined

    run_sync_driver(rb_contract_driver, 'recover-queue', rb_profile, tmp_path)
    recovered = inspect_sync(rb_contract_driver, rb_profile, tmp_path)['queue']
    assert recovered['status'] == 'ready'
    assert recovered['can_write'] is True
    assert recovered['sync_blocked'] is False
    assert recovered['data'] == {'version': 1, 'ops': []}
    assert list(rb_profile.glob('pending_ops.json.corrupt-*')) == quarantined

    # The frozen Python release loads the recovered v1 empty queue.
    output = run_frozen_python(rb_python_100_source, rb_profile, tmp_path, '''
from kitsune.storage import pending_queue
queue = pending_queue.PendingQueue.load()
assert queue.size() == 0
queue.enqueue("add_favorite", 42, 7, {})
print(queue.size())
''')
    assert output.strip() == '1'

    # The queue is usable again after recovery (driver recreates PendingQueue
    # after recover_empty before reuse).
    run_sync_driver(rb_contract_driver, 'mutate-queue', rb_profile, tmp_path)
    final = inspect_sync(rb_contract_driver, rb_profile, tmp_path)['queue']['data']['ops']
    assert len(final) == 5
    assert final[0]['op'] == 'add_favorite' and final[0]['release_id'] == 42
    assert list(rb_profile.glob('pending_ops.json.corrupt-*')) == quarantined
    assert_sentinels(rb_profile, sentinels)


def test_clear_synced_preserves_local_only_state(
    rb_contract_driver, rb_profile, sentinels, tmp_path, rb_python_100_source
):
    # Seed synced + local-only state, queue ownership for two users, device ID
    # and the reindex marker through production APIs.
    run_frozen_python(rb_python_100_source, rb_profile, tmp_path, '''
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
    device_id = run_sync_driver(rb_contract_driver, 'device-id', rb_profile,
                                tmp_path).stdout.strip()
    (rb_profile / 'reindexed_user_id').write_text('7')

    run_sync_driver(rb_contract_driver, 'clear-synced', rb_profile, tmp_path)

    cleared = inspect_sync(rb_contract_driver, rb_profile, tmp_path)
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
    assert not (rb_profile / 'reindexed_user_id').exists()

    # The frozen release confirms the wipe and the surviving local-only state.
    run_frozen_python(rb_python_100_source, rb_profile, tmp_path, '''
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
    assert (rb_profile / 'device_id').read_bytes() == device_id.encode()
    assert_sentinels(rb_profile, sentinels)


def test_vala_player_session_then_python_continues(
        rb_contract_driver, rb_profile, tmp_path, rb_python_100_source):
    result = run_sync_driver(rb_contract_driver, 'player-session', rb_profile, tmp_path)
    report = json.loads(result.stdout)
    assert report['authenticated'] is True
    assert report['authorization'] == 'Bearer fixture-token'
    assert report['timecode_posts'] == 1
    assert report['queued_user_ids'] == [7, 7, 7]
    assert len(report['timecode_batch']) == 3
    batch = {op['release_episode_id']: op for op in report['timecode_batch']}
    assert batch['episode-42-1'] == {
        'release_episode_id': 'episode-42-1', 'time': 240.2, 'is_watched': False}
    assert batch['episode-42-2'] == {
        'release_episode_id': 'episode-42-2', 'time': 0, 'is_watched': True}
    assert batch['episode-42-3'] == {
        'release_episode_id': 'episode-42-3', 'time': 3.0, 'is_watched': False}
    assert report['last_push_at'] > 0
    assert report['queue_size'] == 0
    entries = json.loads((rb_profile / 'watch_positions.json').read_text())['entries']
    assert entries['42_1.0']['pos'] == 240.2
    assert entries['42_2.0']['pos'] == -1
    assert '42_3.0' not in entries
    queue = json.loads((rb_profile / 'pending_ops.json').read_text())
    assert queue['ops'] == []
    run_frozen_python(rb_python_100_source, rb_profile, tmp_path, """
from kitsune.storage import watch_positions
assert watch_positions.get_position(42, 1.0) == 240.2
assert watch_positions.get_position(42, 2.0) == -1
watch_positions.save_position(42, 1.0, 300.05, episode_id='episode-42-1')
assert watch_positions.get_position(42, 1.0) == 300.1
""")
    inspected = inspect_sync(rb_contract_driver, rb_profile, tmp_path)
    assert inspected['positions']['data']['entries']['42_1.0']['pos'] == 300.1