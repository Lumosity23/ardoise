#!/usr/bin/env python3
"""Writes assets/modeles.json: the names, dates and prices of the models a key
gives, from the public catalogue of https://models.dev. To run now and then,
before a release: python3 -I scripts/ardoise/modeles.py [api.json]"""
import datetime, json, pathlib, sys, urllib.request

PROVIDERS = ['anthropic', 'openai', 'mistral', 'deepseek', 'groq', 'xai', 'openrouter']
MAKERS = ('anthropic/', 'openai/', 'google/', 'mistralai/', 'deepseek/', 'x-ai/')

if len(sys.argv) > 1:
    catalogue = json.load(open(sys.argv[1]))
else:
    ask = urllib.request.Request('https://models.dev/api.json', headers={'User-Agent': 'curl/8'})
    catalogue = json.load(urllib.request.urlopen(ask, timeout=60))

kept = {}
for provider in PROVIDERS:
    kept[provider] = {}
    for id, model in sorted(catalogue[provider]['models'].items()):
        if provider == 'openrouter' and not id.startswith(MAKERS):
            continue
        cost, ways = model.get('cost', {}), model['modalities']
        if 'text' not in ways['output']:
            continue
        kept[provider][id] = {
            'name': model['name'],
            'released': model.get('release_date'),
            'family': model.get('family'),
            'price': [cost['input'], cost['output']] if 'input' in cost and 'output' in cost else None,
            'sees': 'image' in ways['input'],
            'tools': bool(model.get('tool_call')),
            **({'status': model['status']} if model.get('status') else {}),
        }
out = pathlib.Path(__file__).resolve().parents[2] / 'assets' / 'modeles.json'
out.write_text(json.dumps({'date': datetime.date.today().isoformat(), 'providers': kept},
                          ensure_ascii=False, separators=(',', ':')) + '\n')
print(out, out.stat().st_size, {p: len(m) for p, m in kept.items()})
