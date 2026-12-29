"""Собирает снимки экранов из тестов в одну страницу screens.html."""
import base64, html, json, pathlib, subprocess

folder = pathlib.Path('screens')
manifest = folder / 'manifest.json'
shots = []
if manifest.exists():
    for test in json.loads(manifest.read_text()):
        for item in test.get('attachments', []):
            path = folder / item['exportedFileName']
            if path.suffix.lower() in ('.png', '.jpg', '.jpeg', '.heic'):
                shots.append((item.get('suggestedHumanReadableName', path.name), path))
figures = []
for name, path in sorted(shots):
    small = folder / (path.stem + '-small.jpg')
    subprocess.run(['sips', '-s', 'format', 'jpeg', '-Z', '1100', str(path), '--out', str(small)], check=True, capture_output=True)
    data = base64.b64encode(small.read_bytes()).decode()
    figures.append(f'<figure><img src="data:image/jpeg;base64,{data}"><figcaption>{html.escape(name.split("_")[0])}</figcaption></figure>')
pathlib.Path('screens.html').write_text(
    '<!DOCTYPE html><meta charset="utf-8"><title>Экраны</title><style>body{margin:16px;display:grid;grid-template-columns:repeat(4,1fr);gap:16px;'
    'font:14px sans-serif;background:#ddd}figure{margin:0}img{width:100%;border-radius:16px}</style>' + (''.join(figures) or 'Снимков нет'),
    encoding='utf-8')
print('снимков:', len(figures))
