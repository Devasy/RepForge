import contextlib
import hashlib
import io
import tempfile
import unittest
from pathlib import Path

import update_play_listing as play


class FakeApi:
    def __init__(self, current=None, images=()):
        self.images = [{'sha256': hashlib.sha256(data).hexdigest()} for data in images]
        self.current = current or {'title': 'Old', 'shortDescription': 'Old', 'fullDescription': 'Old'}
        self.calls = []

    def __call__(self, method, path, body=None):
        self.calls.append((method, path, body))
        if path == '/edits':
            return {'id': 'e1'}
        if method == 'GET' and path.endswith('/phoneScreenshots'):
            return {'images': self.images}
        return dict(self.current) if method == 'GET' else {}

    def sent(self, method):
        return [call for call in self.calls if call[0] == method]


class PlayListingTest(unittest.TestCase):
    listing = {'title': 'New', 'shortDescription': 'Short', 'fullDescription': 'Full'}

    def test_preview_discards_the_edit(self):
        api = FakeApi()
        play.update(api, 'en-GB', self.listing, publish=False)
        self.assertFalse([c for c in api.calls if c[1].endswith(':commit')])
        self.assertEqual(api.calls[-1][:2], ('DELETE', '/edits/e1'))

    def test_publish_sends_only_the_three_texts_then_commits(self):
        api = FakeApi()
        play.update(api, 'en-GB', self.listing, publish=True)
        self.assertEqual(api.sent('PATCH'), [('PATCH', '/edits/e1/listings/en-GB', self.listing)])
        self.assertEqual(api.calls[-1][1], '/edits/e1:commit')

    def test_a_failed_run_discards_the_edit(self):
        api = FakeApi()

        def failing(method, path, body=None):
            result = api(method, path, body)
            if method == 'GET':
                raise RuntimeError('not found')
            return result

        with self.assertRaises(RuntimeError):
            play.update(failing, 'en-GB', self.listing, publish=True)
        self.assertEqual(api.calls[-1][:2], ('DELETE', '/edits/e1'))

    def test_a_failed_cleanup_keeps_the_first_error(self):
        def failing(method, path, body=None):
            if path == '/edits':
                return {'id': 'e1'}
            raise RuntimeError(f'{method} failed')

        with contextlib.redirect_stderr(io.StringIO()) as shown:
            with self.assertRaisesRegex(RuntimeError, 'GET failed'):
                play.update(failing, 'en-GB', self.listing, publish=True)
        self.assertIn('DELETE failed', shown.getvalue())

    def test_a_failed_cleanup_after_a_preview_is_an_error(self):
        api = FakeApi()

        def failing(method, path, body=None):
            if method == 'DELETE':
                raise RuntimeError('DELETE failed')
            return api(method, path, body)

        with self.assertRaisesRegex(RuntimeError, 'DELETE failed'):
            play.update(failing, 'en-GB', self.listing, publish=False)

    def test_nothing_is_committed_when_the_text_already_matches(self):
        api = FakeApi(self.listing)
        self.assertFalse(play.update(api, 'en-GB', self.listing, publish=True))
        self.assertFalse(api.sent('PATCH'))

    def with_screenshots(self, live, publish=True):
        with tempfile.TemporaryDirectory() as folder:
            shots = Path(folder) / 'phoneScreenshots'
            shots.mkdir()
            files = [shots / '1_a.png', shots / '2_b.png']
            for file in files:
                file.write_bytes(file.name.encode())
            api = FakeApi(self.listing, live)
            images = play.read_images(Path(folder))
            return api, files, play.update(api, 'en-GB', self.listing, images, publish=publish)

    def test_new_screenshots_replace_the_old_ones_in_order(self):
        api, files, committed = self.with_screenshots([b'old'])
        path = '/edits/e1/listings/en-GB/phoneScreenshots'
        self.assertTrue(committed)
        self.assertEqual(api.calls[-4:-1], [('DELETE', path, None), *(('POST', path, f) for f in files)])

    def test_matching_screenshots_are_left_alone(self):
        api, _, committed = self.with_screenshots([b'1_a.png', b'2_b.png'])
        self.assertFalse(committed)

    def test_previewing_screenshots_uploads_nothing(self):
        api, _, _ = self.with_screenshots([b'old'], publish=False)
        self.assertEqual([c[:2] for c in api.sent('DELETE')], [('DELETE', '/edits/e1')])
        self.assertEqual(len(api.sent('POST')), 1)

    def test_video_is_read_only_when_present(self):
        with tempfile.TemporaryDirectory() as folder:
            for name in ('title', 'short_description', 'full_description'):
                (Path(folder) / f'{name}.txt').write_text('x', encoding='utf-8')
            self.assertNotIn('video', play.read_listing(Path(folder)))
            (Path(folder) / 'video.txt').write_text('https://www.youtube.com/watch?v=abc\n', encoding='utf-8')
            self.assertEqual(play.read_listing(Path(folder))['video'], 'https://www.youtube.com/watch?v=abc')

    def test_text_over_the_play_limit_is_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            for name in ('title', 'short_description', 'full_description'):
                (Path(folder) / f'{name}.txt').write_text('x' * 31, encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'title'):
                play.read_listing(Path(folder))

    def test_committed_listing_fits(self):
        play.read_listing(play.ROOT / 'play-store' / 'en-GB')


if __name__ == '__main__':
    unittest.main()
