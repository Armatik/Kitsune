# SPDX-License-Identifier: GPL-3.0-or-later

"""Rollback contract: frozen Python 1.0.0 vs native Vala stores.

No current production `kitsune` import: every Python behaviour check runs
in a subprocess against the frozen 1.0.0 archive, so the suite stays
runnable after src/kitsune deletion (S14).
"""

import json
import os
import sys
import time
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parent / 'vala'))
sys.path.insert(0, str(Path(__file__).parent))

from rollback_common import (  # noqa: E402
    assert_sentinels,
    rb_contract_driver,
    inspect,
    rb_profile,
    rb_python_100_source,
    run_driver,
    run_python_100,
    write_sentinels,
)

SEEDED_POSITIONS = {
    'version': 2,
    'entries': {
        '42_1.0': {
            'pos': 120.5,
            'episode_id': None,
            'updated_at': 1700000123.0,
        },
    },
}


def seed_legacy_positions(rb_python_100_source, rb_profile):
    path = rb_profile / 'watch_positions.json'
    path.write_text('{"42_1.0":120.5}\n')
    modified = 1700000123
    os.utime(path, (modified, modified))
    # The frozen release must still see the lazy v1 migration.
    run_python_100(rb_python_100_source, rb_profile, tmp_path_of(rb_profile), '''
from kitsune.storage import watch_positions
assert watch_positions.get_position(42, 1.0) == 120.5
''')


def tmp_path_of(rb_profile):
    return rb_profile.parent


def seed_python_queue(rb_python_100_source, rb_profile, tmp_path):
    """Seed the queue through the frozen 1.0.0 PendingQueue API and return ids."""
    run_python_100(rb_python_100_source, rb_profile, tmp_path, '''
import time
from kitsune.storage import pending_queue
time.time = lambda: 1700000200.75
queue = pending_queue.PendingQueue.load()
queue.enqueue(pending_queue.OP_SAVE_TIMECODE, 42, 7,
              {"episode_id": "episode-42-1", "time": 120.5, "is_watched": False})
queue.enqueue("future_operation", 43, 7, {"future_field": "preserve me"})
operations = queue.peek_ready(time.time())
operations[0].created_at = 1700000000.5
operations[0].attempt_count = 2
operations[0].next_retry_at = 1700000030.5
operations[0].last_error = "temporary network error"
operations[1].created_at = 1700000001.5
queue._save()
import json
print(json.dumps([op.id for op in operations]))
'''.strip())
    return [op['id'] for op in json.loads(
        (rb_profile / 'pending_ops.json').read_text())['ops']]


def expected_queue(operation_ids, rollback_write=False):
    first = {
        'id': operation_ids[0],
        'op': 'save_timecode',
        'release_id': 42,
        'user_id': 7,
        'payload': {
            'episode_id': 'episode-42-1',
            'time': 120.5,
            'is_watched': False,
        },
        'created_at': 1700000000.5,
        'attempt_count': 2,
        'next_retry_at': 1700000030.5,
        'last_error': 'temporary network error',
    }
    if rollback_write:
        first.update({
            'attempt_count': 3,
            'next_retry_at': 1700000330.5,
            'last_error': 'rollback failure',
        })
    return [
        first,
        {
            'id': operation_ids[1],
            'op': 'future_operation',
            'release_id': 43,
            'user_id': 7,
            'payload': {'future_field': 'preserve me'},
            'created_at': 1700000001.5,
            'attempt_count': 0,
            'next_retry_at': 0.0,
            'last_error': None,
        },
    ]


def test_python_vala_python_upgrade_and_rollback(
    rb_contract_driver, rb_profile, tmp_path, rb_python_100_source
):
    sentinels = write_sentinels(rb_profile, {
        'tags.json': b'{"tags":[]}\n',
        'device_id': b'device-sentinel\n',
        'settings.ini': b'[sentinel]\nvalue=unchanged\n',
        'unrelated.json': b'{"do_not_touch":[1,2,3]}\n',
    })

    seed_legacy_positions(rb_python_100_source, rb_profile)
    operation_ids = seed_python_queue(rb_python_100_source, rb_profile, tmp_path)

    run_driver(rb_contract_driver, 'migrate-positions', rb_profile, tmp_path)
    run_driver(rb_contract_driver, 'roundtrip-queue', rb_profile, tmp_path)

    upgraded = inspect(rb_contract_driver, rb_profile, tmp_path)
    assert upgraded['positions']['status'] == 'ready'
    assert upgraded['positions']['data'] == SEEDED_POSITIONS
    assert upgraded['queue']['status'] == 'ready'
    assert upgraded['queue']['data'] == {
        'version': 1,
        'ops': expected_queue(operation_ids),
    }

    # Frozen Python writes again with a pinned clock.
    run_python_100(rb_python_100_source, rb_profile, tmp_path, '''
import time
from kitsune.storage import watch_positions
time.time = lambda: 1700000200.75
watch_positions.set_last_push_at(1700000100.25)
watch_positions.save_position(42, 2.0, 240.25, "episode-42-2")
''')

    # The frozen release reads back its own writes and mutates the queue.
    run_python_100(rb_python_100_source, rb_profile, tmp_path, '''
import json, time
from kitsune.storage import pending_queue, watch_positions
time.time = lambda: 1700000300.5
assert watch_positions.get_position(42, 2.0) == 240.2
assert watch_positions.get_updated_at(42, 2.0) == 1700000200.75
assert watch_positions._load_last_push_at() == 1700000100.25
queue = pending_queue.PendingQueue.load()
assert [op.id for op in queue.peek_ready(1700000400.0)] == ''' + json.dumps(operation_ids) + '''
queue.mark_failure(''' + json.dumps(operation_ids[0]) + ''', "rollback failure")
queue.reset_all_retries()
print(json.dumps({"size": queue.size()}))
''')

    restored = inspect(rb_contract_driver, rb_profile, tmp_path)
    assert restored['positions']['data'] == {
        'version': 2,
        'entries': {
            '42_1.0': {
                'pos': 120.5,
                'episode_id': None,
                'updated_at': 1700000123.0,
            },
            '42_2.0': {
                'pos': 240.2,
                'episode_id': 'episode-42-2',
                'updated_at': 1700000200.75,
            },
        },
        'last_push_at': 1700000100.25,
    }
    expected_operations = expected_queue(operation_ids, rollback_write=True)
    expected_operations[0]['next_retry_at'] = 0.0
    expected_operations[1]['next_retry_at'] = 0.0
    assert restored['queue']['data'] == {'version': 1, 'ops': expected_operations}

    assert_sentinels(rb_profile, sentinels)


@pytest.mark.parametrize(
    ('store_name', 'command', 'contents'),
    [
        ('positions', 'migrate-positions', '{"version":99,"entries":{}}\n'),
        ('queue', 'roundtrip-queue', '{"version":99,"ops":[]}\n'),
    ],
)
def test_unknown_version_save_is_rejected_without_profile_changes(
    rb_contract_driver, rb_profile, tmp_path, store_name, command, contents
):
    sentinels = write_sentinels(rb_profile, {
        'tags.json': b'{"tags":[]}\n',
        'device_id': b'device-sentinel\n',
        'settings.ini': b'[sentinel]\nvalue=unchanged\n',
        'unrelated.json': b'{"do_not_touch":[1,2,3]}\n',
    })
    filename = 'watch_positions.json' if store_name == 'positions' else 'pending_ops.json'
    target = rb_profile / filename
    target.write_text(contents)

    state = inspect(rb_contract_driver, rb_profile, tmp_path)[store_name]
    assert state['status'] == 'unknown-version'
    assert state['can_write'] is False
    assert state['sync_blocked'] is True
    assert state['data'] is None

    rejected = run_driver(rb_contract_driver, command, rb_profile, tmp_path, check=False)
    assert rejected.returncode != 0
    assert target.read_bytes() == contents.encode()
    assert list(rb_profile.glob(f'{filename}.corrupt-*')) == []
    assert_sentinels(rb_profile, sentinels)


@pytest.mark.parametrize('store_name', ['positions', 'queue'])
def test_corrupt_store_is_quarantined_once_without_touching_sentinels(
    rb_contract_driver, rb_profile, tmp_path, store_name
):
    sentinels = write_sentinels(rb_profile, {
        'tags.json': b'{"tags":[]}\n',
        'device_id': b'device-sentinel\n',
        'settings.ini': b'[sentinel]\nvalue=unchanged\n',
        'unrelated.json': b'{"do_not_touch":[1,2,3]}\n',
    })
    filename = 'watch_positions.json' if store_name == 'positions' else 'pending_ops.json'
    target = rb_profile / filename
    corrupt = b'{broken json\n'
    target.write_bytes(corrupt)

    first = inspect(rb_contract_driver, rb_profile, tmp_path)[store_name]
    assert first['status'] == 'corrupt'
    assert first['sync_blocked'] is True
    assert not target.exists()
    quarantined = list(rb_profile.glob(f'{filename}.corrupt-*'))
    assert len(quarantined) == 1
    assert quarantined[0].read_bytes() == corrupt

    second = inspect(rb_contract_driver, rb_profile, tmp_path)[store_name]
    assert second['status'] == 'corrupt'
    assert second['sync_blocked'] is True
    assert list(rb_profile.glob(f'{filename}.corrupt-*')) == quarantined
    assert_sentinels(rb_profile, sentinels)