# SPDX-License-Identifier: GPL-3.0-or-later

"""Shared helpers for the Vala rollback suites.

Deliberately free of any current production `kitsune` import: after the
Python backend deletion these suites must still run against the frozen
1.0.0 archive extracted from the local git tag.
"""

import json
import os
import site
import subprocess
import sys
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).parent.parent.parent
QUEUE_FIXTURE = REPO_ROOT / 'tests' / 'fixtures' / 'contract' / 'sync' / 'pending_ops_v1.json'

# Python 1.0.0 computes module-level storage paths at import time from
# XDG_DATA_HOME, so every frozen-Python subprocess must see the shared
# profile through a symlink before the process starts.
PRELUDE = (
    'import builtins, gettext\n'
    'builtins._ = gettext.gettext\n'
)


@pytest.fixture
def rb_contract_driver():
    configured = os.environ.get('KITSUNE_VALA_CONTRACT_DRIVER')
    if configured:
        return Path(configured)
    candidate = REPO_ROOT / '_build-vala-native' / 'tests' / 'vala' / 'vala-contract-driver'
    if not candidate.is_file():
        pytest.skip('Vala contract driver is not built')
    return candidate


@pytest.fixture
def rb_profile(tmp_path):
    directory = tmp_path / 'profile'
    directory.mkdir()
    return directory


@pytest.fixture(scope='session')
def rb_python_100_source(tmp_path_factory):
    # The local 1.0.0 tag is extracted with git archive: no network access,
    # no install mutation.
    archive = subprocess.run(
        ['git', '-C', str(REPO_ROOT), 'archive', '--format=tar', '1.0.0'],
        check=True, capture_output=True)
    dest = tmp_path_factory.mktemp('kitsune-1.0.0')
    subprocess.run(['tar', '-xf', '-', '-C', str(dest)], input=archive.stdout, check=True)
    for module in ('storage/tags_store.py', 'storage/watch_positions.py',
                   'storage/pending_queue.py', 'storage/episode_index.py',
                   'auth/session.py'):
        assert (dest / 'src' / 'kitsune' / module).is_file(), module
    return dest


def driver_env(tmp_path, profile, gsettings_backend='keyfile'):
    env = os.environ.copy()
    env.update({
        'HOME': str(tmp_path / 'home'),
        'XDG_DATA_HOME': str(tmp_path / 'xdg-data'),
        'XDG_CACHE_HOME': str(tmp_path / 'xdg-cache'),
        'XDG_CONFIG_HOME': str(tmp_path / 'xdg-config'),
        'GSETTINGS_BACKEND': gsettings_backend,
    })
    return env


def run_driver(contract_driver, command, profile, tmp_path, check=True,
               extra_args=(), gsettings_backend='keyfile', schema_dir=None):
    env = driver_env(tmp_path, profile, gsettings_backend)
    if schema_dir is None:
        # The build tree next to the driver ships a freshly compiled schema.
        schema_dir = contract_driver.parent
    schema_dir = Path(schema_dir)
    if schema_dir.joinpath('gschemas.compiled').is_file():
        env['GSETTINGS_SCHEMA_DIR'] = str(schema_dir)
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


def write_sentinels(profile, contents):
    for name, data in contents.items():
        (profile / name).write_bytes(data)
    return contents


def run_python_100(python_100_source, profile, tmp_path, code,
                   gsettings_backend='keyfile', schema_dir=None):
    # XDG_DATA_HOME/kitsune is a symlink to the shared profile directory.
    xdg_data = tmp_path / 'xdg-data-100'
    xdg_data.mkdir(exist_ok=True)
    link = xdg_data / 'kitsune'
    if not link.exists():
        link.symlink_to(profile, target_is_directory=True)
    env = os.environ.copy()
    env.update({
        'HOME': str(tmp_path / 'home'),
        'XDG_DATA_HOME': str(xdg_data),
        'XDG_CACHE_HOME': str(tmp_path / 'xdg-cache-100'),
        'XDG_CONFIG_HOME': str(tmp_path / 'xdg-config'),
        'PYTHONPATH': os.pathsep.join([
            str(python_100_source / 'src'),
            # The isolated HOME hides the user-site keyring install that the
            # frozen auth.token_store imports; keep the host pip dep visible.
            site.getusersitepackages(),
        ]),
        'GSETTINGS_BACKEND': gsettings_backend,
        'KITSUNE_SYNC_FIXTURE': str(QUEUE_FIXTURE),
    })
    if schema_dir is None:
        schema_dir = os.environ.get('KITSUNE_GSETTINGS_SCHEMA_DIR', '')
    schema_dir = Path(schema_dir) if schema_dir else None
    if schema_dir is not None and schema_dir.joinpath('gschemas.compiled').is_file():
        env['GSETTINGS_SCHEMA_DIR'] = str(schema_dir)
    result = subprocess.run(
        [sys.executable, '-c', PRELUDE + code],
        check=False, capture_output=True, text=True, timeout=30, env=env)
    if result.returncode != 0:
        raise AssertionError(f'Python 1.0.0 leg failed:\n{result.stdout}\n{result.stderr}')
    return result.stdout