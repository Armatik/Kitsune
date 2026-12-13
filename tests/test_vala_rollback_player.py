# SPDX-License-Identifier: GPL-3.0-or-later

"""Rollback contract: native player session vs frozen Python 1.0.0.

Runs the driver's player-session command and checks the frozen 1.0.0
release can continue writing positions afterwards. No current production
`kitsune` import (S14).
"""

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent / 'vala'))

from rollback_common import (  # noqa: E402
    rb_contract_driver,
    inspect,
    rb_profile,
    rb_python_100_source,
    run_driver,
    run_python_100,
)


def test_vala_player_session_then_python_continues(
        rb_contract_driver, rb_profile, tmp_path, rb_python_100_source):
    result = run_driver(rb_contract_driver, 'player-session', rb_profile, tmp_path)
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
    run_python_100(rb_python_100_source, rb_profile, tmp_path, """
from kitsune.storage import watch_positions
assert watch_positions.get_position(42, 1.0) == 240.2
assert watch_positions.get_position(42, 2.0) == -1
watch_positions.save_position(42, 1.0, 300.05, episode_id='episode-42-1')
assert watch_positions.get_position(42, 1.0) == 300.1
""")
    inspected = inspect(rb_contract_driver, rb_profile, tmp_path)
    assert inspected['positions']['data']['entries']['42_1.0']['pos'] == 300.1