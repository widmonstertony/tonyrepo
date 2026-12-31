"""Build the public Pages artifact from the one active APT version per package."""
import argparse
import bz2
import gzip
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
from urllib.parse import urljoin

BASE = 'https://widmonstertony.github.io/tonyrepo/'
ROOT = Path(__file__).resolve().parents[1]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def fields(text):
    result = {}
    for line in text.splitlines():
        if not line or line.startswith((' ', '\t')):
            continue
        key, sep, value = line.partition(':')
        require(sep and key not in result, f'Invalid or duplicate field {key}')
        result[key] = value.strip()
    return result


def check_release(root):
    data = (root / 'Packages').read_bytes()
    release = (root / 'Release').read_text()
    for name, decode in [('Packages', bytes), ('Packages.gz', gzip.decompress),
                         ('Packages.bz2', bz2.decompress)]:
        raw = (root / name).read_bytes()
        require(decode(raw) == data, f'Stale {name}')
        for algo in ('md5', 'sha1', 'sha256'):
            digest = hashlib.new(algo, raw).hexdigest()
            require(f'{digest} {len(raw)} {name}' in release.splitlines() or
                    f' {digest} {len(raw)} {name}' in release.splitlines(), f'Stale Release {algo} {name}')
    return data.decode()


def control(path):
    # Read metadata only. Never install packages or run their scripts.
    if shutil.which('dpkg-deb'):
        return fields(subprocess.check_output(['dpkg-deb', '--field', path], text=True))
    # macOS ships bsdtar which understands ar and compressed tar archives.
    members = subprocess.check_output(['tar', 'tf', path], text=True).splitlines()
    member, = [x for x in members if x.startswith('control.tar')]
    archive = subprocess.check_output(['tar', 'xOf', path, member])
    names = subprocess.check_output(['tar', 'tf', '-'], input=archive).decode().splitlines()
    name, = [x for x in names if x in ('control', './control')]
    return fields(subprocess.check_output(['tar', 'xOf', '-', name], input=archive).decode())


def verify(root, row):
    pkg, version, arch = (row[k] for k in ('Package', 'Version', 'Architecture'))
    require(re.fullmatch(r'[a-z0-9][a-z0-9.+-]+', pkg), 'Invalid package ID')
    require(re.fullmatch(r'(?:\d+:)?\d[A-Za-z0-9.+~-]{0,63}', version), f'{pkg} invalid version')
    require(arch == ('all' if pkg == 'com.mac.virtual' else 'iphoneos-arm64'), f'{pkg} unsupported architecture')
    name = f"debs/{pkg}_{version.split(':')[-1]}_{arch}.deb"
    require(row['Filename'].removeprefix('./') == name, f'{pkg} expected {name}')
    path = root / name
    require(path.is_file() and not path.is_symlink(), f'Missing {name}')
    raw = path.read_bytes()
    require(len(raw) == int(row['Size']), f'{name} size mismatch')
    for key in ('SHA256', 'SHA1', 'MD5sum'):
        algo = 'md5' if key == 'MD5sum' else key.lower()
        require(hashlib.new(algo, raw).hexdigest() == row[key], f'{name} {key} mismatch')
    inside = control(path)
    for key in ('Package', 'Version', 'Architecture'):
        require(inside[key] == row[key], f'{name} internal {key} mismatch')
    for field, pattern in [('Depiction', r'depictions/[\w-]+\.html'), ('Icon', r'(?:assets/icons|depictions)/[\w-]+\.png')]:
        link = row[field]
        require(link.startswith(BASE) and re.fullmatch(pattern, link[len(BASE):]) and
                (root / link[len(BASE):]).is_file(), f'{pkg} invalid {field}')
    return name


def replace(pattern, value, text, count=1):
    out, n = re.subn(pattern, value, text)
    require(n == count, f'Expected {count} matches for {pattern} but found {n}')
    return out


def render_card(card, row, name):
    size = int(row['Size'])
    label = f'{size/1048576:.1f} MB' if size >= 1048576 else f'{max(1,round(size/1024))} KB'
    card = replace(r'<div class="version">[^<]+</div>',
                   f"""<div class="version">{row['Version']}　{label}</div>""", card)
    card = replace(r'<a class="btn deb" href="[^"]+"', f'<a class="btn deb" href="{BASE}{name}"', card)
    card = replace(r'(<img class="pkg-icon"[^>]* src=")[^"]+"',
                   lambda m: m[1] + row['Icon'][len(BASE):] + '"', card)
    links = [urljoin(BASE, v) for v in re.findall('href="([^"]+)"', card)]
    require(row['Depiction'] in links and 'sileo://package/'+row['Package'] in links,
            f"Wrong guide or Sileo link for {row['Package']}")
    return card


def render_guide(html, row, name):
    ver = row['Version']
    old, = set(re.findall(r'<h1>.*?<small>([^<]+)</small>', html))
    html = replace(r'(<h1>.*?<small>)[^<]+</small>', lambda m: m[1]+ver+'</small>', html, 3)
    html = replace(r'(<title>[^<]*) '+re.escape(old)+r' Tony Repo</title>',
                   lambda m: m[1]+' '+ver+' Tony Repo</title>', html)
    # Explicit labels leave historical releases and screenshot captions alone.
    def current(m):
        return f'<a data-current-deb href="{BASE}{name}">'+m[1].replace(old, ver)+'</a>'
    return replace(r'<a data-current-deb href="[^"]+">([^<]+)</a>', current, html,
                   3 if row['Package'] in ('com.tony.windowboost','com.tony.clashstability') else 0)


def build(root, out):
    require(not out.exists(), f'Choose a fresh output directory instead of {out}')
    rows = [fields(block) for block in check_release(root).strip().split('\n\n')]
    packages = {r['Package']: r for r in rows}
    require(len(packages) == len(rows) and rows, 'Expected one active version per package')
    names = {key: verify(root, row) for key, row in packages.items()}
    index = (root / 'index.html').read_text()
    seen = set()
    def card(m):
        key = m[1]
        require(key in packages and key not in seen, f'Unexpected catalog card {key}')
        seen.add(key)
        return render_card(m[0], packages[key], names[key])
    index = re.sub(r'<article id="([^"]+)"[^>]*>[\s\S]*?</article>', card, index)
    require(seen == packages.keys(), f'Missing cards for {packages.keys()-seen}')
    out.mkdir(parents=True)
    for file in ('Packages', 'Packages.gz', 'Packages.bz2', 'Release', 'depiction.html', 'LICENSE', 'README.md'):
        if (root/file).exists():
            shutil.copyfile(root/file, out/file)
    for directory in ('debs', 'assets', 'depictions', 'apps', 'sources', 'licenses', 'patches', 'dist'):
        if (root/directory).exists():
            shutil.copytree(root/directory, out/directory, symlinks=True)
    (out/'index.html').write_text(index)
    for key, row in packages.items():
        guide = out / row['Depiction'][len(BASE):]
        guide.write_text(render_guide(guide.read_text(), row, names[key]))
    versions = {key: [row['Version']] for key, row in packages.items()}
    (out/'plugin-versions.json').write_text(json.dumps(versions, sort_keys=True)+'\n')
    print(f'Validated {len(rows)} packages and rendered {out}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    build(ROOT, parser.parse_args().output.resolve())
