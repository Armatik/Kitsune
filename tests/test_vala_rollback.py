# SPDX-License-Identifier: GPL-3.0-or-later

import json
import os
import subprocess
import time
from pathlib import Path

import pytest

from kitsune.storage import pending_queue, watch_positions


@pytest.fixture
def contract_driver():
    configured = os.environ.get('KITSUNE_VALA_CONTRACT_DRIVER')
    if configured:
        return Path(configured)
    candidate = (
        Path(__file__).parent.parent / '_build-vala-native' / 'tests' / 'vala'
        / 'vala-contract-driver'
    )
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
    return directory


@pytest.fixture
def sentinels(profile):
    contents = {
        'tags.json': b'{"sentinel":true}\n',
        'device_id': b'device-sentinel\n',
        'settings.ini': b'[sentinel]\nvalue=unchanged\n',
        'unrelated.json': b'{"do_not_touch":[1,2,3]}\n',
    }
    for name, data in contents.items():
        (profile / name).write_bytes(data)
    return contents


def run_driver(contract_driver, command, profile, tmp_path, check=True):
    env = os.environ.copy()
    env.update({
        'HOME': str(tmp_path / 'home'),
        'XDG_DATA_HOME': str(tmp_path / 'xdg-data'),
        'XDG_CACHE_HOME': str(tmp_path / 'xdg-cache'),
        'XDG_CONFIG_HOME': str(tmp_path / 'xdg-config'),
    })
    result = subprocess.run(
        [str(contract_driver), command, str(profile)],
        check=False,
        capture_output=True,
        text=True,
        timeout=10,
        env=env,
    )
    if check and result.returncode != 0:
        raise AssertionError(
            f'contract driver failed: {result.returncode}\n'
            f'stdout: {result.stdout}\nstderr: {result.stderr}'
        )
    return result


def inspect(contract_driver, profile, tmp_path):
    result = run_driver(contract_driver, 'inspect', profile, tmp_path)
    return json.loads(result.stdout)


def assert_sentinels(profile, sentinels):
    for name, expected in sentinels.items():
        assert (profile / name).read_bytes() == expected


def seed_legacy_positions(profile):
    path = profile / 'watch_positions.json'
    path.write_text('{"42_1.0":120.5}\n')
    modified = 1700000123
    os.utime(path, (modified, modified))
    assert watch_positions.get_position(42, 1.0) == 120.5


def seed_python_queue(profile):
    path = profile / 'pending_ops.json'
    queue = pending_queue.PendingQueue.load(path)
    queue.enqueue(
        pending_queue.OP_SAVE_TIMECODE,
        42,
        7,
        {'episode_id': 'episode-42-1', 'time': 120.5, 'is_watched': False},
    )
    queue.enqueue('future_operation', 43, 7, {'future_field': 'preserve me'})
    operations = queue.peek_ready(time.time())
    operations[0].created_at = 1700000000.5
    operations[0].attempt_count = 2
    operations[0].next_retry_at = 1700000030.5
    operations[0].last_error = 'temporary network error'
    operations[1].created_at = 1700000001.5
    queue._save()
    return [operation.id for operation in operations]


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
    contract_driver, profile, sentinels, tmp_path, monkeypatch
):
    seed_legacy_positions(profile)
    operation_ids = seed_python_queue(profile)

    run_driver(contract_driver, 'migrate-positions', profile, tmp_path)
    run_driver(contract_driver, 'roundtrip-queue', profile, tmp_path)

    upgraded = inspect(contract_driver, profile, tmp_path)
    assert upgraded['positions']['status'] == 'ready'
    assert upgraded['positions']['data'] == {
        'version': 2,
        'entries': {
            '42_1.0': {
                'pos': 120.5,
                'episode_id': None,
                'updated_at': 1700000123.0,
            },
        },
    }
    assert upgraded['queue']['status'] == 'ready'
    assert upgraded['queue']['data'] == {
        'version': 1,
        'ops': expected_queue(operation_ids),
    }

    monkeypatch.setattr(watch_positions.time, 'time', lambda: 1700000200.75)
    watch_positions.set_last_push_at(1700000100.25)
    watch_positions.save_position(42, 2.0, 240.25, 'episode-42-2')

    rolled_back_queue = pending_queue.PendingQueue.load(profile / 'pending_ops.json')
    assert [operation.id for operation in rolled_back_queue.peek_ready(1700000400.0)] == operation_ids
    monkeypatch.setattr(pending_queue.time, 'time', lambda: 1700000300.5)
    rolled_back_queue.mark_failure(operation_ids[0], 'rollback failure')
    rolled_back_queue.reset_all_retries()

    restored = inspect(contract_driver, profile, tmp_path)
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

    assert watch_positions.get_position(42, 2.0) == 240.2
    assert watch_positions.get_updated_at(42, 2.0) == 1700000200.75
    assert watch_positions._load_last_push_at() == 1700000100.25
    final_queue = pending_queue.PendingQueue.load(profile / 'pending_ops.json')
    assert [operation.id for operation in final_queue.peek_ready(1.0)] == operation_ids
    assert_sentinels(profile, sentinels)


@pytest.mark.parametrize(
    ('store_name', 'command', 'contents'),
    [
        ('positions', 'migrate-positions', '{"version":99,"entries":{}}\n'),
        ('queue', 'roundtrip-queue', '{"version":99,"ops":[]}\n'),
    ],
)
def test_unknown_version_save_is_rejected_without_profile_changes(
    contract_driver, profile, sentinels, tmp_path, store_name, command, contents
):
    filename = 'watch_positions.json' if store_name == 'positions' else 'pending_ops.json'
    target = profile / filename
    target.write_text(contents)

    state = inspect(contract_driver, profile, tmp_path)[store_name]
    assert state['status'] == 'unknown-version'
    assert state['can_write'] is False
    assert state['sync_blocked'] is True
    assert state['data'] is None

    rejected = run_driver(contract_driver, command, profile, tmp_path, check=False)
    assert rejected.returncode != 0
    assert target.read_bytes() == contents.encode()
    assert list(profile.glob(f'{filename}.corrupt-*')) == []
    assert_sentinels(profile, sentinels)


@pytest.mark.parametrize('store_name', ['positions', 'queue'])
def test_corrupt_store_is_quarantined_once_without_touching_sentinels(
    contract_driver, profile, sentinels, tmp_path, store_name
):
    filename = 'watch_positions.json' if store_name == 'positions' else 'pending_ops.json'
    target = profile / filename
    corrupt = b'{broken json\n'
    target.write_bytes(corrupt)

    first = inspect(contract_driver, profile, tmp_path)[store_name]
    assert first['status'] == 'corrupt'
    assert first['sync_blocked'] is True
    assert not target.exists()
    quarantined = list(profile.glob(f'{filename}.corrupt-*'))
    assert len(quarantined) == 1
    assert quarantined[0].read_bytes() == corrupt

    second = inspect(contract_driver, profile, tmp_path)[store_name]
    assert second['status'] == 'corrupt'
    assert second['sync_blocked'] is True
    assert list(profile.glob(f'{filename}.corrupt-*')) == quarantined
    assert_sentinels(profile, sentinels)
