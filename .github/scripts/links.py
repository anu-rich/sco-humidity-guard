"""Checks the links of README.md and of the other texts that lead into this repository.

    python3 .github/scripts/links.py

README.md names the files of this repository by their full address on main, never by a relative link. The reason is Open
Exchange, which shows a copy of it: there the target of every relative link is replaced by its full address wherever that
text stands. A link to docs/X.md then breaks one to docs/X.md#section, and a link to the folder python breaks the
command python3. Links to a section of README.md itself (#install) stay as they are.
Here each of these addresses is looked up in this checkout: the file or folder, and the section. In the other texts
relative links are fine, and are looked up as well. Exit status 1 when one leads nowhere.
"""
import glob
import os
import re
import sys
from urllib.parse import unquote

REPO = 'https://github.com/anu-rich/sco-humidity-guard/'
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))


def text_of(path):
    """The text without its code blocks, whose brackets are not links."""
    with open(os.path.join(ROOT, path), encoding='utf-8') as f:
        return re.sub(r'^```.*?^```', '', f.read(), flags=re.S | re.M)


def sections(path):
    """The names GitHub gives to the headings of a text."""
    names = {}
    for heading in re.findall(r'^#{1,6} +(.+?) *$', text_of(path), flags=re.M):
        shown = re.sub(r'\[([^\]]*)\]\([^)]*\)', r'\1', heading)
        name = re.sub(r'[^\w\- ]', '', shown.lower()).replace(' ', '-')
        names[name] = names.get(name, -1) + 1
    return {name + (f'-{i}' if i else '') for name, last in names.items() for i in range(last + 1)}


def wrong(path, section, folder=None):
    """Why a place in this checkout does not exist, or ''."""
    full = os.path.join(ROOT, path)
    if not os.path.exists(full):
        return 'no such file'
    if folder is not None and folder != os.path.isdir(full):
        return 'a folder has /tree/ in its address, a file /blob/ or /raw/'
    if section and section not in sections(path):
        return 'no such section'
    return ''


def main():
    errors, count = [], 0
    for source in ['README.md', *sorted(glob.glob('docs/*.md', root_dir=ROOT)), 'powerbi/README.md', 'data/own/README.md']:
        for target in re.findall(r'\]\(([^)\s]+)\)', text_of(source)) + re.findall(r'(?:href|src)="([^"]+)"', text_of(source)):
            own = re.match(re.escape(REPO) + r'(blob|tree|raw)/main/([^#?]+)(?:#(.+))?$', target)
            if own:
                why = wrong(unquote(own.group(2)), own.group(3), folder=own.group(1) == 'tree')
            elif re.match(r'https?:|mailto:', target):
                continue
            else:
                path, _, section = target.partition('#')
                if source == 'README.md' and path:
                    why = 'a relative link, which Open Exchange breaks: ' + REPO + 'blob/main/' + target
                else:
                    why = wrong(os.path.normpath(os.path.join(os.path.dirname(source), unquote(path))) if path else source, section)
            count += 1
            if why:
                errors.append(f'{source}: {target}: {why}')
    print('\n'.join(errors + [f'{count} links into this repository, {len(errors)} wrong']))
    return 1 if errors else 0


if __name__ == '__main__':
    sys.exit(main())
