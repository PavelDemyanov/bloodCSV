"""Verify native/WebKit coverage without treating document content as UI strings."""
import ast
import json
from pathlib import Path
import re
import subprocess

root = Path(__file__).resolve().parents[1]
resources = root / 'Resources'
studio = resources / 'Studio'
russian = re.compile('[А-Яа-яЁё]')
literal = r'"(?:[^"\\\n]|\\.)*"'
sequence = re.compile(r'@?' + literal + r'(?:\s+@?' + literal + r')*')
placeholder = re.compile(r'%(?:[0-9.]*)(?:ll|l|z)?[@ui%dsfg]')


def unique(pairs):
    result = {}
    for key, value in pairs:
        assert key not in result, f'Duplicate translation: {key}'
        assert value.strip() and not russian.search(value), f'Check English translation: {key} = {value}'
        assert placeholder.findall(key) == placeholder.findall(value), f'Format mismatch: {key}'
        result[key] = value
    return result


for path in resources.glob('*.lproj/*.strings'):
    subprocess.run(['plutil', '-lint', str(path)], check=True, stdout=subprocess.DEVNULL)
source = (resources / 'en.lproj/Localizable.strings').read_text()
native = unique((json.loads(k), json.loads(v)) for k, v in
                re.findall(rf'^({literal}) = ({literal});$', source, re.M))
assert len(native) == len(re.findall(r'^"', source, re.M))

for path in sorted((root / 'Source').glob('*')):
    if path.suffix not in {'.cpp', '.mm', '.h', '.hpp'}:
        continue
    text = path.read_text()
    if path.name == 'IO.cpp':
        # Literal header names used to infer whether a CSV starts with a header.
        text = re.sub(r'static const std::unordered_set<string> keys = \{.*?\};', '', text, flags=re.S)
    for match in sequence.finditer(text):
        if not russian.search(match.group()):
            continue
        key = ''.join(ast.literal_eval(s) for s in re.findall(literal, match.group()))
        if path.name == 'Codec.cpp' and key.startswith(' ст но то на '):
            continue  # letter-pair frequencies for encoding detection
        if path.name == 'Settings.mm' and key == 'Русский':
            continue  # language name in its own language
        if path.name == 'Editor.mm' and key == 'АВСЕНКМОРТХУ':
            continue  # normalize cell addresses typed with a Russian keyboard layout
        before = text[:match.start()].rstrip()
        # Codec and plan identifiers are selected by index, then translated.
        if path.name in {'Plan.cpp', 'Codec.cpp'} and 'char *names[] = {' in before.split(';')[-1]:
            assert key in native and 'pk::tr(names[' in text
            continue
        assert before.endswith(('PKL(', 'PKAction(', 'pk::tr(')) or (
            path.name == 'StudioSession.mm' and before.endswith('action =')
        ), f'{path.name}: unmarked string {key!r}'
        assert key in native, f'{path.name}: missing {key!r}'

language = (studio / 'language.js').read_text()
table = language.split('const englishLabels = {', 1)[1].split('};', 1)[0].strip().rstrip(',')
labels = json.loads('{' + table + '}', object_pairs_hook=unique)
for path in sorted(studio.glob('*.js')):
    for raw in re.findall(rf'uiText\(\s*({literal})\s*\)', path.read_text()):
        key = json.loads(raw)
        assert key in labels, f'{path.name}: missing {key!r}'

# The native undo manager must also be able to display all browser action names.
catalog = (studio / 'catalog.js').read_text().split('const operations = ', 1)[0]
operations = re.findall(rf'\[\s*"[A-Za-z]+",\s*({literal})', catalog)
assert len(operations) >= 50
for raw in operations:
    key = json.loads(raw)
    assert native[key].casefold() == labels[key].casefold(), f'Different Undo translation for {key}'

print(f'Validated {len(native)} native and {len(labels)} WebKit translations, {len(operations)} action names')
