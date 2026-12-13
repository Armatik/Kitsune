# SPDX-License-Identifier: GPL-3.0-or-later

import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

from kitsune import tags_store
from kitsune.storage import episode_index, watch_positions

REPO_ROOT = Path(__file__).parent.parent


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
def sentinels(profile):
    contents = {
        'device_id': b'device-sentinel\n',
        'login_token': b'login-token-sentinel\n',
        'settings.ini': b'[sentinel]\nvalue=unchanged\n',
        'unrelated.json': b'{"do_not_touch":[1,2,3]}\n',
        'pending_ops.json': (
            b'{"version":1,"ops":[{"id":"op-1","op":"future_operation","release_id":43,'
            b'"user_id":7,"payload":{"future_field":"preserve me"},"created_at":1700000001.5,'
            b'"attempt_count":0,"next_retry_at":0.0,"last_error":null}]}\n'),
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
    env.setdefault('GSETTINGS_BACKEND', 'keyfile')
    result = subprocess.run(
        [str(contract_driver), command, str(profile)],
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
    # The local 1.0.0 tag points at 2dd8eff. git archive is a local source
    # extraction: no network access, no install mutation.
    archive = subprocess.run(
        ['git', '-C', str(REPO_ROOT), 'archive', '--format=tar', '1.0.0'],
        check=True, capture_output=True)
    dest = tmp_path_factory.mktemp('kitsune-1.0.0')
    subprocess.run(['tar', '-xf', '-', '-C', str(dest)], input=archive.stdout, check=True)
    assert (dest / 'src' / 'kitsune' / 'storage' / 'tags_store.py').is_file()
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
        'XDG_CONFIG_HOME': str(tmp_path / 'xdg-config'),
        'PYTHONPATH': str(python_100_source / 'src'),
    })
    env.setdefault('GSETTINGS_BACKEND', 'keyfile')
    result = subprocess.run(
        [sys.executable, '-c',
         # tags_store calls _() at module level; install the gettext builtin
         # before any kitsune import (the app's main.py does this in production).
         'import builtins, gettext, sys\n'
         'builtins._ = gettext.gettext\n'
         'from kitsune.storage import tags_store\n'
         'sys.modules["kitsune.tags_store"] = tags_store\n' + code],
        check=False, capture_output=True, text=True, timeout=30, env=env)
    if result.returncode != 0:
        raise AssertionError(f'Python 1.0.0 leg failed:\n{result.stdout}\n{result.stderr}')
    return result.stdout


def test_vala_python_vala_library_roundtrip(
    contract_driver, profile, sentinels, tmp_path, monkeypatch
):
    # Vala writes first: tags migration + membership, positions, index, scan.
    (profile / 'tags.json').write_text(json.dumps({'tags': [
        {'id': 'favorites', 'name': 'Избранное', 'icon_type': 'symbolic',
         'icon_value': 'starred-symbolic', 'builtin': True, 'order': 0,
         'releases': [42], 'color': '#000000'},
    ]}, ensure_ascii=False))
    run_driver(contract_driver, 'migrate-tags', profile, tmp_path)
    run_driver(contract_driver, 'mutate-positions', profile, tmp_path)
    (profile / 'episode_index.json').write_text(json.dumps(
        {'version': 1, 'index': {'episode-42-1': {'release_id': 42, 'ordinal': 1.0}}}))
    run_driver(contract_driver, 'roundtrip-index', profile, tmp_path)
    run_driver(contract_driver, 'roundtrip-scan', profile, tmp_path)

    # Python reads Vala-written data with zero reset/migration surprises.
    tags_store._cache = None
    tags_store._cache_path = None
    assert tags_store.get_tag('favorites')['name'] == 'Favorites'
    assert tags_store.is_favorited(42)
    assert len(tags_store.get_all_tags()) == 6
    assert watch_positions.get_position(42, 2.5) == 240.2
    assert watch_positions.get_episode_id(42, 2.5) == 'episode-42-2'
    assert watch_positions.get_position(42, 3.0) == -1
    assert watch_positions.get_position(42, 5.0) == 0
    assert episode_index.lookup('episode-42-1') == (42, 1.0)
    assert isinstance(episode_index.lookup('episode-42-1')[1], float)

    # Python writes back.
    monkeypatch.setattr(watch_positions.time, 'time', lambda: 1700000300.75)
    watch_positions.set_last_push_at(1700000100.25)
    tags_store.toggle_favorite(42)
    tags_store.create_tag('Мой тег', 'emoji', '🦊')
    watch_positions.save_position(42, 4.0, 300.05, 'episode-42-4')
    watch_positions.mark_completed_many(42, [(7.0, 'e7'), (8.0, 'e8')])
    episode_index.add_from_release_data(42, {'episodes': [
        {'id': 'episode-42-9', 'ordinal': 9.0}]})

    # Vala inspects the final state.
    state = inspect(contract_driver, profile, tmp_path)
    assert state['tags']['status'] == 'ready'
    tags = {tag['id']: tag for tag in state['tags']['data']['tags']}
    assert 42 not in tags['favorites']['releases']
    user = [tag for tag in tags.values() if not tag['builtin']]
    assert len(user) == 1 and user[0]['name'] == 'Мой тег'
    entries = state['positions']['data']['entries']
    assert entries['42_2.5']['pos'] == 240.2
    assert entries['42_4.0'] == {
        'pos': 300.1, 'episode_id': 'episode-42-4', 'updated_at': 1700000300.75}
    assert entries['42_7.0']['pos'] == -1
    assert entries['42_7.0']['updated_at'] == entries['42_8.0']['updated_at']
    assert state['positions']['data']['last_push_at'] == 1700000100.25
    assert state['index']['data']['index']['episode-42-9'] == {'release_id': 42, 'ordinal': 9.0}
    assert_sentinels(profile, sentinels)


def test_real_python_100_upgrade_and_rollback(
    contract_driver, profile, sentinels, tmp_path, python_100_source
):
    # Leg 1: the frozen 1.0.0 release seeds the profile in a subprocess.
    run_python_100(python_100_source, profile, tmp_path, '''
from kitsune import tags_store
from kitsune.storage import watch_positions, episode_index, auto_collections
tags_store.toggle_favorite(42)
tags_store.create_tag("Legacy tag", "emoji", "\\U0001F98A")
watch_positions.set_last_push_at(1700000100.25)
watch_positions.save_position(42, 2.5, 240.25, "episode-42-2")
watch_positions.mark_completed(42, 1.0, "episode-42-1")
episode_index.add_from_release_data(42, {"episodes": [{"id": "episode-42-1", "ordinal": 1.0}]})
auto_collections.record_scan_time(1700000000.5)
''')
    assert watch_positions.get_position(42, 2.5) == 240.2

    # Leg 2: Vala reads and changes the same profile.
    state = inspect(contract_driver, profile, tmp_path)
    assert state['positions']['data']['entries']['42_2.5']['pos'] == 240.2
    assert state['positions']['data']['last_push_at'] == 1700000100.25
    assert state['scan']['last_scan'] == 1700000000.5
    run_driver(contract_driver, 'migrate-tags', profile, tmp_path)
    run_driver(contract_driver, 'mutate-positions', profile, tmp_path)
    run_driver(contract_driver, 'roundtrip-index', profile, tmp_path)

    # Leg 3: the frozen release reads Vala writes and writes again.
    output = run_python_100(python_100_source, profile, tmp_path, '''
import json
from kitsune import tags_store
from kitsune.storage import watch_positions, episode_index
assert tags_store.is_favorited(42)
assert tags_store.get_tag("favorites")["name"] == "Favorites"
assert watch_positions.get_position(42, 2.5) == 240.2
assert watch_positions.get_position(42, 3.0) == -1
assert watch_positions.get_position(42, 5.0) == 0
assert watch_positions._load_last_push_at() == 1700000100.25
mapping = episode_index.lookup("episode-42-1")
assert mapping == (42, 1.0) and isinstance(mapping[1], float)
tags_store.toggle_favorite(42)
watch_positions.save_position(42, 4.0, 300.05, "episode-42-4")
print(json.dumps({"favorite": tags_store.is_favorited(42),
                  "pos": watch_positions.get_position(42, 4.0)}))
''')
    assert json.loads(output) == {'favorite': False, 'pos': 300.1}

    # Leg 4: Vala inspects the post-rollback state; sentinels never changed.
    final = inspect(contract_driver, profile, tmp_path)
    entries = final['positions']['data']['entries']
    assert entries['42_4.0']['pos'] == 300.1
    assert entries['42_4.0']['episode_id'] == 'episode-42-4'
    assert 42 not in [
        release for tag in final['tags']['data']['tags']
        if tag['id'] == 'favorites' for release in tag['releases']]
    assert final['queue']['data']['ops'][0]['op'] == 'future_operation'
    assert_sentinels(profile, sentinels)


def test_preferences_and_local_clears_survive_python_100_rollback(
    contract_driver, profile, sentinels, tmp_path, python_100_source
):
    run_python_100(python_100_source, profile, tmp_path, '''
from gi.repository import Gio
from kitsune.storage import tags_store, watch_positions
settings = Gio.Settings(schema_id="net.armatik.Kitsune")
settings.set_int("last-user-id", 7)
settings.sync()
tags_store.toggle_favorite(42)
for tag_id in ("watching", "watched", "planned", "postponed", "abandoned"):
    tags_store.add_release(tag_id, 42)
tag = tags_store.create_tag("Legacy custom", "emoji", "\\U0001F98A")
tags_store.add_release(tag["id"], 42)
watch_positions.save_position(42, 1.0, 120.5, "episode-42-1")
watch_positions.mark_completed(42, 2.0, "episode-42-2")
assert len(tags_store.get_all_tags()) == 7
assert watch_positions.get_count() == 2
''')

    run_driver(contract_driver, 'mutate-settings', profile, tmp_path)
    run_driver(contract_driver, 'clear-preferences', profile, tmp_path)

    run_python_100(python_100_source, profile, tmp_path, '''
import json
from gi.repository import Gio
from kitsune.storage import tags_store, watch_positions
settings = Gio.Settings(schema_id="net.armatik.Kitsune")
expected = {
    "preferred-quality": "480",
    "volume": 0.35,
    "release-page-style": "accent",
    "accent-fade-duration": 3000,
    "accent-mobile-enabled": True,
    "accent-glass-effect": True,
    "accent-color-points": 6,
    "player-show-close-button": True,
    "player-show-rotate-button": True,
    "blur-unwatched-episodes": False,
    "auto-collections-watch-events": False,
    "auto-collections-idle-scan": False,
    "tags-view-mode": "list",
    "navbar-desktop": "[\\"tags\\",\\"catalog\\"]",
    "navbar-mobile": "[\\"genres\\",\\"catalog\\"]",
    "navbar-sync": False,
    "navbar-sheet-style": "list",
    "search-category-order": "[\\"tags\\",\\"anime\\"]",
    "adult-warning-disabled": True,
}
for key, value in expected.items():
    getter = settings.get_double if key == "volume" else (
        settings.get_boolean if isinstance(value, bool) else (
            settings.get_int if isinstance(value, int) else settings.get_string))
    actual = getter(key)
    assert actual == value, (key, actual, value)
assert settings.get_int("last-user-id") == 7
builtin_ids = {"favorites", "watching", "watched", "planned", "postponed", "abandoned"}
tags = tags_store.get_all_tags()
assert {tag["id"] for tag in tags} == builtin_ids
assert all(tag["builtin"] and tag["releases"] == [] for tag in tags)
assert watch_positions.snapshot() == {}
with open(tags_store._TAGS_FILE.parent / "pending_ops.json") as stream:
    ops = json.load(stream)["ops"]
future_ops = [op for op in ops if op["op"] == "future_operation"]
assert len(future_ops) == 1
assert future_ops[0]["op"] == "future_operation"
assert future_ops[0]["user_id"] == 7
assert future_ops[0]["payload"] == {"future_field": "preserve me"}
timecodes = [op for op in ops if op["op"] == "save_timecode"]
assert len(timecodes) == 2
assert {op["payload"]["episode_id"] for op in timecodes} == {
    "episode-42-1", "episode-42-2"}
for op in timecodes:
    assert op["release_id"] == 42 and op["user_id"] == 7
    assert op["payload"]["time"] == 0
    assert op["payload"]["is_watched"] is False
favorites = [op for op in ops if op["op"] == "remove_favorite"]
assert len(favorites) == 1
assert favorites[0]["release_id"] == 42 and favorites[0]["user_id"] == 7
assert favorites[0]["payload"] == {}
collections = [op for op in ops if op["op"] == "remove_collection"]
assert len(collections) == 5
assert {op["payload"]["collection_type"] for op in collections} == {
    "WATCHING", "WATCHED", "PLANNED", "POSTPONED", "ABANDONED"}
for op in collections:
    assert op["release_id"] == 42 and op["user_id"] == 7
''')
    assert_sentinels(profile, {
        name: expected for name, expected in sentinels.items()
        if name != 'pending_ops.json'
    })


@pytest.mark.parametrize(
    ('filename', 'command', 'contents', 'status'),
    [
        ('episode_index.json', 'roundtrip-index', '{"version":99,"index":{}}\n', 'unknown-version'),
        ('tags.json', 'migrate-tags', '{"tags":{}}\n', 'corrupt'),
        ('tags.json', 'migrate-tags', '{broken json\n', 'corrupt'),
    ],
)
def test_unknown_and_corrupt_library_stores_are_rejected(
    contract_driver, profile, sentinels, tmp_path, filename, command, contents, status
):
    target = profile / filename
    target.write_text(contents)
    key = 'index' if filename == 'episode_index.json' else 'tags'
    state = inspect(contract_driver, profile, tmp_path)[key]
    assert state['status'] == status
    assert state['can_write'] is False
    assert state['sync_blocked'] is True
    rejected = run_driver(contract_driver, command, profile, tmp_path, check=False)
    assert rejected.returncode != 0
    if status == 'unknown-version':
        assert target.read_bytes() == contents.encode()
        assert list(profile.glob(f'{filename}.corrupt-*')) == []
    else:
        quarantined = list(profile.glob(f'{filename}.corrupt-*'))
        assert len(quarantined) == 1
        assert quarantined[0].read_bytes() == contents.encode()
    assert_sentinels(profile, sentinels)


def test_corrupt_tags_explicit_recovery_keeps_quarantine(
    contract_driver, profile, sentinels, tmp_path, python_100_source
):
    target = profile / 'tags.json'
    target.write_bytes(b'{broken json\n')
    first = inspect(contract_driver, profile, tmp_path)['tags']
    assert first['status'] == 'corrupt' and first['sync_blocked'] is True
    quarantined = list(profile.glob('tags.json.corrupt-*'))
    assert len(quarantined) == 1

    # Ordinary mutations stay blocked until explicit recovery.
    rejected = run_driver(contract_driver, 'migrate-tags', profile, tmp_path, check=False)
    assert rejected.returncode != 0
    run_driver(contract_driver, 'recover-tags', profile, tmp_path)
    recovered = inspect(contract_driver, profile, tmp_path)['tags']
    assert recovered['can_write'] is True and recovered['sync_blocked'] is False
    assert len(recovered['data']['tags']) == 6
    assert all(tag['releases'] == [] for tag in recovered['data']['tags'])
    assert list(profile.glob('tags.json.corrupt-*')) == quarantined

    # The frozen Python release loads the recovered file with zero reset and
    # never touches the quarantine file.
    run_python_100(python_100_source, profile, tmp_path, '''
from kitsune import tags_store
assert len(tags_store.get_all_tags()) == 6
assert tags_store.get_tag("favorites")["name"] == "Favorites"
''')
    assert list(profile.glob('tags.json.corrupt-*')) == quarantined
    assert_sentinels(profile, sentinels)


def test_corrupt_index_explicit_recovery_keeps_quarantine(
    contract_driver, profile, sentinels, tmp_path
):
    target = profile / 'episode_index.json'
    target.write_bytes(b'{broken json\n')
    first = inspect(contract_driver, profile, tmp_path)['index']
    assert first['status'] == 'corrupt' and first['sync_blocked'] is True
    quarantined = list(profile.glob('episode_index.json.corrupt-*'))
    assert len(quarantined) == 1
    rejected = run_driver(contract_driver, 'roundtrip-index', profile, tmp_path, check=False)
    assert rejected.returncode != 0
    run_driver(contract_driver, 'recover-index', profile, tmp_path)
    recovered = inspect(contract_driver, profile, tmp_path)['index']
    assert recovered['can_write'] is True and recovered['sync_blocked'] is False
    assert recovered['data'] == {'version': 1, 'index': {}}
    assert list(profile.glob('episode_index.json.corrupt-*')) == quarantined
    assert_sentinels(profile, sentinels)


def test_library_ui_mutations_roundtrip(
    contract_driver, profile, sentinels, tmp_path, python_100_source
):
    run_driver(contract_driver, 'mutate-library', profile, tmp_path)
    state = inspect(contract_driver, profile, tmp_path)
    tags = {tag['id']: tag for tag in state['tags']['data']['tags']}
    assert tags['favorites']['releases'] == [42]
    assert tags['watched']['releases'] == [42]
    assert tags['watching']['releases'] == []
    assert all(tag['builtin'] for tag in tags.values())
    assert state['positions']['data']['entries'] == {}

    run_python_100(python_100_source, profile, tmp_path, '''
from kitsune import tags_store
from kitsune.storage import watch_positions
assert tags_store.is_favorited(42)
assert 42 in tags_store.get_release_ids_for_tag("watched")
assert watch_positions.get_position(42, 1.0) == 0
tags_store.toggle_favorite(42)
watch_positions.mark_completed(42, 1.0, "e1")
''')
    final = inspect(contract_driver, profile, tmp_path)
    final_tags = {tag['id']: tag for tag in final['tags']['data']['tags']}
    assert final_tags['favorites']['releases'] == []
    assert final['positions']['data']['entries']['42_1.0']['pos'] == -1
    assert_sentinels(profile, sentinels)


def test_storage_sources_have_no_ui_or_transport_dependencies():
    storage_dir = REPO_ROOT / 'src' / 'vala' / 'storage'
    sources = list(storage_dir.glob('*.vala'))
    assert sources
    for path in sources:
        text = path.read_text()
        for forbidden in ('Gtk.', 'Adw.', 'Soup.', 'ApiTransport', 'ApiClient'):
            assert forbidden not in text, f'{path.name} must not depend on {forbidden}'
