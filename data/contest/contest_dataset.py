"""The contest dataset for the offline tools: the tests' oracles and the own-dataset generator.

The application downloads the dataset inside IRIS at setup (HGuard.Data.Download). The tests and the
generator need the same files outside IRIS, so this module downloads them as listed in dataset.json
(repository, pinned commit, SHA-256 of each file) into a cache folder and checks every file:

    python3 data/contest/contest_dataset.py      # download (once) and print the folder

Folder: CONTEST_DATA_DIR when set (files already there, for example an offline copy; they are checked
too), otherwise .cache/contest-dataset/<commit>/ at the repository root. Standard library only.
"""
import hashlib
import json
import os
import sys
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
MANIFEST = os.path.join(HERE, 'dataset.json')
USER_AGENT = 'sco-humidity-guard-tests/0.1'


class DatasetError(Exception):
    pass


def manifest():
    with open(MANIFEST, encoding='utf-8') as f:
        return json.load(f)


def sha256(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as f:
        for block in iter(lambda: f.read(65536), b''):
            digest.update(block)
    return digest.hexdigest()


def is_good(path, entry):
    return os.path.isfile(path) and os.path.getsize(path) == entry['bytes'] and sha256(path) == entry['sha256']


def folder(root=ROOT):
    """The folder with every file of the dataset, checked; downloads what is missing."""
    doc = manifest()
    target = os.environ.get('CONTEST_DATA_DIR') or os.path.join(root, '.cache', 'contest-dataset', doc['commit'])
    os.makedirs(target, exist_ok=True)
    for entry in doc['files']:
        path = os.path.join(target, os.path.basename(entry['path']))
        if is_good(path, entry):
            continue
        url = doc['download'] + entry['path']
        try:
            request = urllib.request.Request(url, headers={'User-Agent': USER_AGENT})
            with urllib.request.urlopen(request, timeout=60) as response:
                data = response.read()
        except OSError as error:
            raise DatasetError(f'Cannot download {url}: {error}. The tests need the contest dataset from '
                               f'{doc["repository"]} (commit {doc["commit"][:7]}); set CONTEST_DATA_DIR to a folder '
                               f'that holds its files to work offline.') from error
        if len(data) != entry['bytes'] or hashlib.sha256(data).hexdigest() != entry['sha256']:
            raise DatasetError(f'{url} does not match dataset.json (size or SHA-256); not using it')
        with open(path, 'wb') as f:
            f.write(data)
    return target


def csv_path(name, root=ROOT):
    return os.path.join(folder(root), name)


if __name__ == '__main__':
    try:
        print(folder())
    except DatasetError as error:
        sys.exit(str(error))
