"""Offline regression tests for verified Threads shared video resolution."""
import sys
import types
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

# Load the pure parsing helpers without requiring the bundled executable's Python.
source = (Path(__file__).parents[1] / 'Plugins/vitract/yt_dlp_plugins/extractor/vitract_threads.py').read_text()
module = types.ModuleType('threads_helpers')
exec(source.split('from yt_dlp.extractor.common import InfoExtractor')[0], module.__dict__)
BASE = 'https://www.threads.com/@test/post/ABCDE123'
CARD = '<a href="' + BASE + '">post</a><div class="LinkAttachmentOuterContainer"><a href="{}">shared</a></div>'

class ThreadsTests(unittest.TestCase):
    def fetch_with_response(self, status=200, request_error=None, bundled_certs=True):
        context = Mock()
        response = Mock(status=status)
        response.getheader.side_effect = lambda name, default=None: {
            'Content-Type': 'text/html', 'Content-Length': '2',
        }.get(name, default)
        response.read.side_effect = [b'ok', b'']
        connection = Mock()
        connection.getresponse.return_value = response
        connection.request.side_effect = request_error
        certifi = types.ModuleType('certifi')
        certifi.where = lambda: '/bundled/certifi/cacert.pem'
        with patch.dict(sys.modules, {'certifi': certifi if bundled_certs else None}), \
             patch.object(module.ssl, 'create_default_context', return_value=context) as create_context, \
             patch.object(module.http.client, 'HTTPSConnection', return_value=connection) as https:
            try:
                result = module._fetch_embed(BASE + '/embed', 10)
            finally:
                create_context.assert_called_once_with()
                https.assert_called_once_with('www.threads.com', 443, timeout=10, context=context)
                connection.close.assert_called_once()
                if bundled_certs:
                    context.load_verify_locations.assert_called_once_with(cafile='/bundled/certifi/cacert.pem')
                else:
                    context.load_verify_locations.assert_not_called()
        return result

    def test_fetch_uses_bundled_ca_with_default_tls_verification(self):
        self.assertEqual(self.fetch_with_response(), 'ok')

    def test_fetch_without_optional_certifi_uses_system_trust(self):
        self.assertEqual(self.fetch_with_response(bundled_certs=False), 'ok')

    def test_certificate_failure_is_not_video_unavailable(self):
        with self.assertRaises(module.ThreadsError) as raised:
            self.fetch_with_response(request_error=module.ssl.SSLCertVerificationError(1, 'test certificate failure'))
        self.assertEqual(raised.exception.code, 'threads_tls_error')
        self.assertIn('certificate verification failed', str(raised.exception))

    def test_network_failure_is_not_video_unavailable(self):
        with self.assertRaises(module.ThreadsError) as raised:
            self.fetch_with_response(request_error=ConnectionResetError('test reset'))
        self.assertEqual(raised.exception.code, 'threads_network_error')

    def test_http_status_is_preserved(self):
        with self.assertRaises(module.ThreadsError) as raised:
            self.fetch_with_response(status=429)
        self.assertEqual(raised.exception.code, 'threads_http_error')
        self.assertIn('HTTP 429', str(raised.exception))

    def test_verified_card(self):
        info = module.parse_threads_embed(CARD.format('https://l.facebook.com/l.php?u=https%3A%2F%2Fwww.instagram.com%2Fp%2FABCDE99%2F'), BASE + '/media', 2)
        self.assertEqual(info['url'], 'https://www.instagram.com/p/ABCDE99/')
        self.assertEqual(info['vitract_video_index'], 2)

    def test_unrelated_links_not_followed(self):
        for link in ['https://instagram.com.evil.test/p/ABCDE99/', 'https://www.instagram.com/accounts/login/', 'http://www.instagram.com/p/ABCDE99/', 'https://user:pass@www.instagram.com/p/ABCDE99/', 'https://l.facebook.com/l.php?u=https://127.0.0.1/a']:
            with self.assertRaises(module.ThreadsError):
                module.parse_threads_embed(CARD.format(link), BASE)
        with self.assertRaises(module.ThreadsError):
            module.parse_threads_embed(CARD.format('https://www.instagram.com/p/ABCDE99/').replace('LinkAttachmentOuterContainer','BodyTextContainer'), BASE)

    def test_identity_required(self):
        with self.assertRaises(module.ThreadsError):
            module.parse_threads_embed(CARD.format('https://www.instagram.com/p/ABCDE99/').replace('ABCDE123','OTHER12'), BASE)

    def test_direct_video_keeps_priority(self):
        html = CARD.format('https://www.instagram.com/p/ABCDE99/') + '<video src="https://a.cdninstagram.com/video.mp4"></video>'
        info = module.parse_threads_embed(html, BASE)
        self.assertEqual(info['formats'][0]['url'], 'https://a.cdninstagram.com/video.mp4')
        self.assertNotIn('_type', info)

    def test_mixed_carousel_filters_photos(self):
        first = {'id':'first', 'formats':[{'url':'https://a.cdninstagram.com/first.mp4'}]}
        second = {'id':'second', 'formats':[{'url':'https://a.cdninstagram.com/second.mp4'}]}
        raw = {'_type':'playlist','entries':[{'id':'photo','formats':[]}, first, second]}
        info = module.select_shared_video(raw, 2)
        self.assertEqual(info['id'], 'second')
        self.assertEqual(info['vitract_video_count'], 2)
        with self.assertRaises(module.ThreadsError): module.select_shared_video(raw, 3)
        with self.assertRaises(module.ThreadsError): module.select_shared_video({'formats':[]}, 1)

if __name__ == '__main__': unittest.main()
