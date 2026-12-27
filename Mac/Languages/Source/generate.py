"""Generate all macOS language resources offline with Python 3.9 or later.

Catalog.json maps English UI keys to original 7-Zip numeric IDs, with optional
per-language overrides. Theme.txt contains additional macOS translations.
Use an English key as the fallback when the selected catalog lacks a message.
"""
from pathlib import Path
import json
import plistlib
import re

source = Path(__file__).resolve().parent
output = source.parent
app = output.parent
catalog = json.loads((source / 'Catalog.json').read_text(encoding='utf-8'))
theme_keys = [
    "Theme", "Light", "Dark", "Show in Finder", "Show hidden files",
    "Clear favorites", "Save", "Replace file…", "Move to Trash",
    "Remove from archive", "Auto",
]


def read_lang(path):
    """Match the numbered lines, escaping and blank entries of CPP/Common/Lang.cpp."""
    lines = path.read_text(encoding='utf-8-sig').splitlines()
    assert lines[0] == ';!@Lang2@!UTF-8!', path
    entries = {}
    credits = []
    number = -1024
    for line in lines[1:]:
        if line.isascii() and line.isdigit():
            number = int(line)
            continue
        if line.startswith(';'):
            if line[1:].strip():
                credits.append(line[1:].strip())
        elif line.strip():
            line = re.sub(r'\\([nt\\])', lambda m: {'n': '\n', 't': '\t', '\\': '\\'}[m[1]], line)
            # Strip Windows mnemonic keys, preserving escaped literal ampersands.
            line = re.sub(r'\s*[(（]&[a-zA-Z][)）]', '', line)
            line = line.replace("&&", "\u0001").replace("&", "").replace("\u0001", "&")
            entries[number] = line.strip().replace("...", "…")
        number += 1
    assert entries[0] == '7-Zip', path
    return entries, credits


def localize(key, spec, code, entries):
    fallback = spec.get('en', key)
    if isinstance(spec.get(code), str):
        return spec[code]
    if code == 'en':
        return fallback
    label = entries.get(spec.get('id'))
    if not label:
        return fallback
    if '%@' in key:
        label = label.replace('{0}', '%@')
    for token in ('%@', '{0}'):
        if label.count(token) != key.count(token):
            return fallback
    if key.endswith('…') and not label.endswith('…'):
        label += '…'
    elif not key.endswith('…'):
        label = label.rstrip('…')
    if key.endswith(':') and not label.endswith((':', '：')):
        label += ':'
    elif not key.endswith(':'):
        label = label.rstrip(':：')
    return label or fallback


for line in (source / 'Theme.txt').read_text(encoding='utf-8').splitlines():
    code, values = line.split(' ', 1)
    for key, label in zip(theme_keys, values.split('|')):
        catalog[key][code] = label

# Newly added English messages remain usable before translation is available.
for folder in [app, app.parent / 'FinderExtension']:
    for path in folder.glob('*.swift'):
        for key in re.findall(r'\btr\(\s*"([^"\\]+)"\s*\)', path.read_text(encoding='utf-8')):
            if re.search(r"[A-Za-z]", key) and not re.search(r"[\u0400-\u04FF]", key):
                catalog.setdefault(key, {})

notes = [
    '7-Zip 26.06 language resources',
    'Copyright (C) 1999-2026 Igor Pavlov.',
    'Converted from the original Lang directory for this unofficial macOS port.',
    'Additional messages and theme options are specific to this port. See License.txt.', ''
]
options = []
for path in sorted((source / 'Lang').glob('*.t?t')):
    entries, credits = read_lang(path)
    code = path.stem
    name = entries.get(2) or entries[1]
    if code == 'mng2':
        name = entries[1]  # The private-use MenkCode alphabet requires a specific font.
    options.append((entries[1], code, name))
    notes.extend([entries[1] + ' (' + code + ')', *credits, ''])
    strings = {k: localize(k, v, code, entries) for k, v in catalog.items()}
    for key, value in strings.items():
        assert value, (code, key)
        assert key.count('%@') == value.count('%@'), (code, key, value)
    dest = output / (code + '.lproj')
    dest.mkdir(exist_ok=True)
    (dest / 'Localizable.strings').write_bytes(plistlib.dumps(strings, fmt=plistlib.FMT_BINARY))

assert len(options) == 93
index = [[code, name] for _, code, name in sorted(options)]
(output / 'index.json').write_text(json.dumps(index, ensure_ascii=False), encoding='utf-8')
(output / 'CREDITS.txt').write_text('\n'.join(notes), encoding='utf-8')
print(f'Generated {len(catalog)} entries in each of {len(options)} catalogs.')
