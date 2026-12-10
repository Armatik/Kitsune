# SPDX-License-Identifier: GPL-3.0-or-later

import json
import os
import sys
from pathlib import Path

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'src'))

from kitsune import watch_positions as wp
from kitsune.models.catalog import CatalogResponse
from kitsune.models.collection import CollectionEntry, Timecode
from kitsune.models.franchise import Franchise
from kitsune.models.release import Release
from kitsune.models.user import User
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
    assert release.name.english is None
    assert release.year == 0
    assert release.is_ongoing is False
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


def test_catalog_fixture_supports_pagination_aliases():
    catalog = CatalogResponse.from_dict(load_case('models.catalog.pagination'))

    assert [release.id for release in catalog.releases] == [42]
    assert catalog.meta.current_page == 2
    assert catalog.meta.last_page == 5
    assert catalog.meta.total == 9


def test_franchise_fixture_preserves_nested_release_and_image_fallback():
    franchise = Franchise.from_dict(load_case('models.franchise.defensive'))

    assert franchise.id == 'franchise-1'
    assert franchise.name == 'Contract franchise'
    assert franchise.name_english is None
    assert franchise.image == 'https://anilibria.top/media/franchise-preview.jpg'
    assert franchise.first_year == 2020
    assert franchise.last_year is None
    assert [release.id for release in franchise.releases] == [42]


def test_user_fixture_accepts_string_avatar():
    user = User.from_dict(load_case('models.user.avatar'))

    assert user.id == 7
    assert user.login == 'contract-user'
    assert user.avatar == 'https://anilibria.top/media/avatar.jpg'
    assert user.is_banned is False


def test_collection_fixture_preserves_entry_and_timecode_fields():
    data = load_case('models.collection.defensive')
    entry = CollectionEntry.from_dict(data['entry'])
    timecode = Timecode.from_dict(data['timecode'])

    assert entry.release_id == 42
    assert entry.type_of_collection == 'WATCHING'
    assert timecode.episode_id == 'episode-42-1'
    assert timecode.time == 120.5
    assert timecode.is_watched is False


def test_media_url_fixture_matches_current_url_policy():
    for case in load_case('media.urls')['cases']:
        user = User.from_dict({'avatar': case['input']})
        assert user.avatar == case['expected'], case['id']


def test_legacy_unknown_version_stores_drop_contents_but_native_must_be_read_only(
    mock_positions,
    tmp_path,
):
    positions = load_case('storage.watch_positions.unknown_version')
    queue_data = load_case('storage.pending_ops.unknown_version')
    assert positions['version'] == 99
    assert queue_data['version'] == 99

    positions_source = FIXTURES / 'storage/watch-positions-unknown-version.json'
    queue_source = FIXTURES / 'storage/pending-ops-unknown-version.json'
    mock_positions.write_text(positions_source.read_text())
    queue_path = tmp_path / 'pending_ops.json'
    queue_path.write_text(queue_source.read_text())

    # Python 1.0.0 is the legacy oracle only. Native stores must reject writes
    # and preserve unknown versions instead of reproducing this data loss.
    assert wp._load() == {}
    assert wp.get_position(42, 1.0) == 0
    assert PendingQueue.load(queue_path).size() == 0
    assert mock_positions.read_bytes() == positions_source.read_bytes()
    assert queue_path.read_bytes() == queue_source.read_bytes()


def test_legacy_malformed_stores_load_empty_but_native_must_quarantine(
    mock_positions,
    tmp_path,
):
    positions_source = FIXTURES / 'storage/watch-positions-malformed.json'
    queue_source = FIXTURES / 'storage/pending-ops-malformed.json'
    for source in (positions_source, queue_source):
        try:
            json.loads(source.read_text())
        except json.JSONDecodeError:
            pass
        else:
            raise AssertionError(f'{source.name} must contain malformed JSON')

    mock_positions.write_text(positions_source.read_text())
    queue_path = tmp_path / 'pending_ops.json'
    queue_path.write_text(queue_source.read_text())

    # Native recovery must quarantine malformed bytes, not silently continue
    # with the legacy empty state and overwrite user data on a later save.
    assert wp._load() == {}
    assert PendingQueue.load(queue_path).size() == 0
    assert mock_positions.read_bytes() == positions_source.read_bytes()
    assert queue_path.read_bytes() == queue_source.read_bytes()


def test_position_key_fixture_matches_python_repr_and_rounding():
    data = load_case('storage.position_keys')
    for case in data['keys']:
        assert f"{case['release_id']}_{case['ordinal']}" == case['key']
    for case in data['rounding']:
        assert round(case['input'], 1) == case['expected']


def test_tags_fixtures_match_python_migration(mock_tags):
    from kitsune import tags_store

    source = FIXTURES / 'storage/tags-current.json'
    mock_tags.write_text(source.read_text())
    tags_store._cache = None
    tags_store._cache_path = None
    tags = tags_store.get_all_tags()
    favorites = tags_store.get_tag('favorites')
    # BUG-015: builtin presentation re-synced, releases untouched.
    assert favorites['name'] == 'Favorites'
    assert favorites['icon_value'] == '⭐'
    assert favorites['color'] == '#e5a50a'
    assert favorites['releases'] == [42]
    user = tags_store.get_tag('a1b2c3d4')
    assert user['name'] == 'Мой тег'
    assert user['future_field'] == {'keep': True}
    assert [t['id'] for t in tags][:6] == [
        'favorites', 'watching', 'watched', 'planned', 'postponed', 'abandoned']

    legacy = FIXTURES / 'storage/tags-legacy-minimal.json'
    mock_tags.write_text(legacy.read_text())
    tags_store._cache = None
    tags_store._cache_path = None
    assert [t['id'] for t in tags_store.get_all_tags()] == [
        'favorites', 'watching', 'watched', 'planned', 'postponed', 'abandoned']
    assert tags_store.get_release_ids_for_tag('favorites') == [42]


def test_episode_index_fixture_keeps_float_ordinals(mock_episode_index):
    from kitsune.storage import episode_index

    data = load_case('storage.episode_index.v1')
    mock_episode_index.write_text(json.dumps(data))
    episode_index._cache = None
    mapping = episode_index.lookup('episode-42-1')
    assert mapping == (42, 1.0)
    assert isinstance(mapping[1], float)
    assert f'{mapping[0]}_{mapping[1]}' == '42_1.0'
    assert episode_index.lookup('episode-42-2') == (42, 2.5)
    assert episode_index.lookup('missing') is None
