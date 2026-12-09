# SPDX-License-Identifier: GPL-3.0-or-later

import json
import os
import sys
from pathlib import Path

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'src'))

from kitsune import watch_positions as wp
from kitsune.models.release import Release
from kitsune.storage.pending_queue import PendingQueue

FIXTURES = Path(__file__).parent / 'fixtures' / 'contract'


def load_manifest():
    return json.loads((FIXTURES / 'manifest.json').read_text())


def load_case(case_id):
    case = next(case for case in load_manifest()['cases'] if case['id'] == case_id)
    return json.loads((FIXTURES / case['path']).read_text())


def test_contract_manifest_fixtures_exist():
    manifest = load_manifest()
    assert manifest['schema'] == 1
    for case in manifest['cases']:
        assert (FIXTURES / case['path']).is_file(), case['id']


def test_v1_positions_fixture_matches_legacy_loader(mock_positions):
    data = load_case('storage.watch_positions.v1')
    assert data == {'42_1.0': 120.5}

    mock_positions.write_text(json.dumps(data))
    assert wp.get_position(42, 1.0) == 120.5
    assert wp.get_episode_id(42, 1.0) is None


def test_v2_positions_fixture_preserves_fields(mock_positions):
    data = load_case('storage.watch_positions.v2')
    mock_positions.write_text(json.dumps(data))

    assert wp._load() == data['entries']
    assert wp.get_position(42, 1.0) == 120.5
    assert wp.get_episode_id(42, 1.0) == 'episode-42-1'
    assert wp.get_updated_at(42, 1.0) == 1700000000.5
    assert wp._load_last_push_at() == 1700000100.25


def test_pending_queue_fixture_preserves_unknown_operation(tmp_path):
    data = load_case('storage.pending_ops.v1')
    path = tmp_path / 'pending_ops.json'
    path.write_text(json.dumps(data))

    queue = PendingQueue.load(path)
    assert queue.size() == 2
    assert queue._ops[1].op == 'future_operation'
    queue._save()

    assert json.loads(path.read_text()) == data


def test_release_defensive_fixture_matches_legacy_defaults():
    release = Release.from_dict(load_case('models.release.defensive'))

    assert release.id == 42
    assert release.name.main == 'Defensive release'
    assert release.alias == 'defensive-release'
    assert release.description is None
    assert release.poster is None
    assert release.poster_preview is None
    assert release.type == 'TV'
    assert release.season is None
    assert release.age_rating == 'R16_PLUS'
    assert release.is_adult is False
    assert release.episodes_total is None
    assert release.publish_day == ''
    assert release.genres == []
    assert release.episodes == []
    assert release.members == []
    assert release.torrents == []
