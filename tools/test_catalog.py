import re
import unittest

from catalog import BASE, ROOT, fields, render_card, render_guide, verify


class CatalogTest(unittest.TestCase):
    def setUp(self):
        self.row = next(fields(b) for b in (ROOT/'Packages').read_text().split('\n\n')
                        if b.startswith('Package: com.tony.wechatmcp\n'))

    def test_bad_filename_and_hash(self):
        for change in [{'Filename': 'debs/other.deb'}, {'Version': '9.9.9'},
                       {'SHA256': '0'*64}, {'Size': '0'}, {'Architecture': 'all'}]:
            with self.subTest(change=change), self.assertRaises(ValueError):
                verify(ROOT, {**self.row, **change})

    def test_upgrade_replaces_stale_links_in_all_languages(self):
        name = 'debs/com.tony.wechatmcp_9.9.9-1+test_iphoneos-arm64.deb'
        row = {**self.row, 'Version': '9.9.9-1+test'}
        card = re.search(r'<article id="com\.tony\.wechatmcp".*?</article>',
                         (ROOT/'index.html').read_text(), re.S)[0]
        card = re.sub('class="btn deb" href="[^"]+"', 'class="btn deb" href="broken.deb"', card)
        result = render_card(card, row, name)
        self.assertIn(BASE+name, result)
        self.assertNotIn('broken.deb', result)
        self.assertIn('class="version">9.9.9-1+test', result)
        guide = (ROOT/'depictions/wechatmcp.html').read_text()
        self.assertEqual(render_guide(guide, row, name).count('<small>9.9.9-1+test</small>'), 3)
        with self.assertRaises(ValueError):
            render_card(card.replace('class="btn deb"', 'class="other"'), row, name)


if __name__ == '__main__':
    unittest.main()
