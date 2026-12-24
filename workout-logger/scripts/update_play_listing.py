"""Update the Google Play text, images and video link from play-store/<language>/."""
import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = 'com.devasy.repforge'
API = f'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{PACKAGE}'
UPLOAD = API.replace('.com/', '.com/upload/', 1)
SCOPE = 'https://www.googleapis.com/auth/androidpublisher'
FIELDS = {
    'title': ('title', 30),
    'shortDescription': ('short_description', 80),
    'fullDescription': ('full_description', 4000),
}
IMAGE_TYPES = ('icon', 'featureGraphic', 'phoneScreenshots')


def read_listing(folder):
    listing = {}
    for field, (name, limit) in FIELDS.items():
        text = (folder / f'{name}.txt').read_text(encoding='utf-8').strip()
        if not 0 < len(text) <= limit:
            raise ValueError(f'{name} has {len(text)} characters; Play allows 1 to {limit}')
        listing[field] = text
    video = folder / 'video.txt'
    if video.exists():
        listing['video'] = video.read_text(encoding='utf-8').strip()
    return listing


def read_images(folder):
    found = {kind: sorted([*folder.glob(f'{kind}.png'), *folder.glob(f'{kind}/*.png')]) for kind in IMAGE_TYPES}
    return {kind: files for kind, files in found.items() if files}


def changed_images(api, path, images):
    changed = {}
    for kind, files in images.items():
        live = [image['sha256'] for image in api('GET', f'{path}/{kind}').get('images', [])]
        if live != [hashlib.sha256(file.read_bytes()).hexdigest() for file in files]:
            changed[kind] = files
            print(f'{kind}: {len(live)} live, {len(files)} new')
    return changed


def replace_images(api, path, images):
    for kind, files in images.items():
        api('DELETE', f'{path}/{kind}')
        for file in files:
            api('POST', f'{path}/{kind}', file)


def update(api, language, listing, images=None, *, publish):
    edit = f"/edits/{api('POST', '/edits', {})['id']}"
    path = f'{edit}/listings/{language}'
    committed = False
    try:
        current = api('GET', path)
        changed = {key: text for key, text in listing.items() if current.get(key) != text}
        for key, text in changed.items():
            print(f'--- {key} now\n{current.get(key)}\n+++ {key} new\n{text}\n')
        pictures = changed_images(api, path, images or {})
        if (changed or pictures) and publish:
            if changed:
                api('PATCH', path, listing)
            replace_images(api, path, pictures)
            api('POST', f'{edit}:commit')
            committed = True
            print('Sent to Google Play. Changes can wait for Google review.')
        else:
            print('Preview only; nothing was changed.' if changed or pictures else 'The listing already matches.')
    except Exception:
        try:
            api('DELETE', edit)
        except Exception as error:
            print(f'The unused draft was not discarded: {error}', file=sys.stderr)
        raise
    if not committed:
        api('DELETE', edit)
    return committed


def google_api(key_json):
    from google.auth.transport.requests import AuthorizedSession
    from google.oauth2.service_account import Credentials

    credentials = Credentials.from_service_account_info(json.loads(key_json), scopes=[SCOPE])
    session = AuthorizedSession(credentials)

    def call(method, path, body=None):
        if isinstance(body, Path):
            response = session.post(
                f'{UPLOAD}{path}?uploadType=media',
                data=body.read_bytes(), headers={'Content-Type': 'image/png'}, timeout=120,
            )
        else:
            response = session.request(method, API + path, json=body, timeout=60)
        if not response.ok:
            raise RuntimeError(f'{method} {path} failed ({response.status_code}): {response.text}')
        return response.json() if response.content else {}

    return call


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--language', default='en-GB')
    parser.add_argument('--publish', action='store_true', help='without this, only preview')
    args = parser.parse_args()
    try:
        folder = ROOT / 'play-store' / args.language
        api = google_api(os.environ['PLAY_STORE_JSON_KEY'])
        update(api, args.language, read_listing(folder), read_images(folder / 'images'), publish=args.publish)
    except (ValueError, OSError, KeyError, RuntimeError) as error:
        print(f'Error: {error}', file=sys.stderr)
        sys.exit(1)
