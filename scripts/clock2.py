#!/usr/bin/env python3
"""Build and audit the full-screen Clockology schema-6 subset used by this skill."""
import argparse
import base64
from copy import deepcopy
import json
from pathlib import Path
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import uuid
import zipfile

ROOT = Path(__file__).resolve().parent.parent
DEFAULTS = json.loads((ROOT / 'assets/schema6.json').read_text(encoding='utf-8'))
HANDS = {'twelveHours', 'twentyFourhours', 'minute', 'seconds'}


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def uid():
    return str(uuid.uuid4()).upper()


def png_size(blob):
    require(blob[:8] == b'\x89PNG\r\n\x1a\n' and blob[12:16] == b'IHDR' and
            blob[-8:-4] == b'IEND', 'Missing or incomplete PNG')
    return struct.unpack('>II', blob[16:24])


def archive(doc, thumb):
    # Values in this keyed NSDictionary are NSData, not references to local files.
    U = plistlib.UID
    objects = ['$null', {'NS.keys': [U(2), U(3)], 'NS.objects': [U(4), U(5)], '$class': U(6)},
               'faceSettingsData', 'thumbnailImageData',
               json.dumps(doc, ensure_ascii=False, separators=(',', ':'), allow_nan=False).encode(),
               thumb, {'$classname': 'NSDictionary', '$classes': ['NSDictionary', 'NSObject']}]
    return plistlib.dumps({'$version': 100000, '$archiver': 'NSKeyedArchiver',
                           '$top': {'root': U(1)}, '$objects': objects},
                          fmt=plistlib.FMT_BINARY, sort_keys=False)


def unpack(raw):
    p = plistlib.loads(raw)
    require(p['$archiver'] == 'NSKeyedArchiver', 'Expected a keyed archive')
    objects = p['$objects']
    root = objects[p['$top']['root'].data]
    items = {}
    for key, value in zip(root['NS.keys'], root['NS.objects']):
        obj = objects[value.data]
        if isinstance(obj, dict):
            obj = obj['NS.data']
        items[objects[key.data]] = obj
    return json.loads(items['faceSettingsData']), items['thumbnailImageData']


def audit(raw):
    doc, thumb = unpack(raw)
    require(doc['schemaVersion'] == 6 and doc['faceFamily'] == 'fullScreen',
            'This checker supports fullScreen schema 6 only')
    groups = doc['complicationSettings']
    require([g['clkComplicatonFamily'] for g in groups] == [999] + [7] * 6,
            'Expected a full-screen group and six placeholders')
    require(all(not g['layerSettings'] for g in groups[1:]), 'Unexpected layers in other groups')
    layers = groups[0]['layerSettings']
    require(layers and layers[0]['type'] == 'image', 'Expected a background image first')
    ids = [doc['id']] + [g['id'] for g in groups] + [l['uid'] for l in layers]
    require(len({uuid.UUID(x) for x in ids}) == len(ids), 'Duplicate IDs')
    info = []
    for j, layer in enumerate(layers):
        kind = layer['type']
        desc = layer['customLayerName']
        require(kind in ('image', 'date', 'hand'), f'Layer {j}: unsupported type {kind}')
        require(set(DEFAULTS['layer']) <= set(layer), f'Layer {j}: incomplete settings')
        cfg = layer['handLayerSetting']
        require(cfg['kind'] in HANDS, f"Layer {j}: invalid handLayerSetting.kind {cfg['kind']!r}")
        require(layer['width'] > 0 and layer['height'] > 0, f'Layer {j}: bad dimensions')
        data = base64.b64decode(layer['imageLayerSetting']['imageData'], validate=True)
        if kind == 'date':
            fmt = layer['dateLayerSetting']
            font = layer['textLayerSetting']
            require(font['fontName'] and font['ptSize'] > 0 and fmt['customFormat']
                    and fmt['formatType'] == 'Custom', f'Layer {j}: incomplete date settings')
            require(data[:4] in (b'\x00\x01\x00\x00', b'OTTO'), f'Layer {j}: invalid font')
            value = fmt['customFormat'] + ' ' + font['fontName']
        else:
            size = png_size(data)
            if kind == 'hand':
                require(cfg['format'] == 'image', f'Layer {j}: expected image hand')
            value = (cfg['kind'] + ' ' if kind == 'hand' else '') + '%dx%d' % size
        info.append([j, kind, desc, layer['xPos'], layer['yPos'], value])
    return {'name': doc['name'], 'schema': 6, 'thumbnail': png_size(thumb), 'layers': info}


def bundle(spec_path, out):
    spec = json.loads(spec_path.read_text(encoding='utf-8'))
    require(set(spec) == {'name', 'layers'}, 'Expected only name and layers in the manifest')
    base = spec_path.resolve().parent
    doc = deepcopy(DEFAULTS['document'])
    title = spec['name'].strip()
    require(title and out.suffix == '.clock2', 'Supply a name and a .clock2 output')
    doc.update(id=uid(), name=title, origFilename=out.name, complicationSettings=[])
    for i in range(7):
        group = deepcopy(DEFAULTS['inactive' if i else 'group'])
        group.update(id=uid(), date=time.time()-978307200, layerSettings=[],
                     longDescription='' if i else 'Full Screen - ' + title)
        doc['complicationSettings'].append(group)
    layers = doc['complicationSettings'][0]['layerSettings']
    for j, entry in enumerate(spec['layers']):
        kind = entry['type']
        require(kind in ('image', 'hand', 'date'), f'Unsupported type {kind}')
        allowed = {'type', 'file', 'label', 'x', 'y', 'w', 'h', 'shadow'}
        allowed |= {'image':set(), 'hand':{'kind','clockwise'},
                    'date':{'format','font','size','color','uppercase'}}[kind]
        require(not set(entry)-allowed, f'Unknown layer keys {set(entry)-allowed}')
        for k in ('shadow', 'clockwise', 'uppercase'):
            require(k not in entry or type(entry[k]) is bool, f'Layer {j}: use a boolean for {k}')
        require(not Path(entry['file']).is_absolute(), f'Layer {j}: expected a relative asset path')
        path = (base / entry['file']).resolve()
        require(base in path.parents and path.is_file(), f'Layer {j}: expected a local asset under {base}')
        data = path.read_bytes()
        layer = deepcopy(DEFAULTS['layer'])
        layer.update(uid=uid(), type=kind, name=kind, customLayerName=entry.get('label', path.stem),
                     xPos=entry.get('x', 0), yPos=entry.get('y', 0))
        img = layer['imageLayerSetting']
        img.update(imageData=base64.b64encode(data).decode('ascii'), filename='')
        if kind == 'date':
            size = entry['size']
            require(type(size) is int and size > 0, f'Layer {j}: use a positive integer for font size')
            color = entry.get('color', '#191919FF')
            require(re.fullmatch(r'#[0-9A-Fa-f]{8}', color), 'Use #RRGGBBAA')
            layer.update(isForegroundLayer=True, colorHex=color,
                         width=max(100, size), height=max(20, size))
            layer['dateLayerSetting'].update(formatType='Custom', customFormat=entry['format'])
            layer['textLayerSetting'].update(fontName=entry['font'], fontFilename=path.name,
                ptSize=size, fontType='custom', casingType='uppercase' if entry.get('uppercase') else 'unmodified')
            img.update(preserveTransparency=False)
        else:
            img.update(filename=uid()+'.png', preserveTransparency=True)
            layer.update(width=199, height=242)
            if kind == 'hand':
                layer['handLayerSetting'].update(kind=entry['kind'], format='image',
                    clockwiseRotation=entry.get('clockwise', True), endAngle=360)
        if entry.get('shadow'):
            layer.update(isShadowEnabled=True, isCustomShadowEnabled=True, shadowRadius=1,
                         shadowXPosition=1, shadowYPosition=1, shadowColorHex='#24170E60')
        for src, dst in [('w','width'), ('h','height')]:
            if src in entry:
                layer[dst] = entry[src]
        for k in ['width','height','xPos','yPos']:
            require(type(layer[k]) is int, f'Layer {j}: use whole points for {k}')
        layers.append(layer)
    require(layers and layers[0]['type']=='image', 'Put the plate first')
    return doc


def build(args):
    out = args.output.resolve()
    zip_path = out.with_suffix('.zip')
    previews = out.with_name(out.stem+'-previews')
    for dest in [out, zip_path] + ([] if args.thumb else [previews]):
        require(not dest.exists(), f'Already exists: {dest}. Choose a new name.')
    doc = bundle(args.spec, out)
    out.parent.mkdir(parents=True, exist_ok=True)
    first = doc['complicationSettings'][0]['layerSettings'][0]
    cover = args.thumb.read_bytes() if args.thumb else base64.b64decode(first['imageLayerSetting']['imageData'])
    raw = archive(doc, cover)
    audit(raw)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        tmp = Path(tmp)
        if not args.thumb:
            require(shutil.which('swift'), 'Use macOS Swift or provide a rendered PNG with --thumb')
            staged = tmp/'source.clock2'
            staged.write_bytes(raw)
            subprocess.run(['swift', str(ROOT/'scripts/render.swift'), str(staged), str(tmp/'previews'),
                            args.at, args.locale], check=True)
            cover = (tmp/'previews'/'thumbnail.png').read_bytes()
            raw = archive(doc, cover)
        info = audit(raw)
        require(unpack(raw) == (doc, cover), 'Round trip failed')
        with zipfile.ZipFile(tmp/'face.zip', 'w', zipfile.ZIP_DEFLATED) as z:
            z.writestr(out.name, raw)
        with zipfile.ZipFile(tmp/'face.zip') as z:
            require(z.testzip() is None and z.read(out.name) == raw, 'ZIP check failed')
        with out.open('xb') as f:
            f.write(raw)
        with zip_path.open('xb') as f:
            f.write((tmp/'face.zip').read_bytes())
        if not args.thumb:
            (tmp/'previews').rename(previews)
        return info


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    cmds = parser.add_subparsers(dest='cmd', required=True)
    check = cmds.add_parser('check')
    check.add_argument('file', type=Path)
    make = cmds.add_parser('build')
    make.add_argument('spec', type=Path)
    make.add_argument('output', type=Path)
    make.add_argument('--thumb', type=Path, help='Use supplied PNG instead of running macOS Swift')
    make.add_argument('--at', default='2027-01-11 10:08:00')
    make.add_argument('--locale', default='zh_CN')
    args = parser.parse_args()
    try:
        print(json.dumps(audit(args.file.read_bytes()) if args.cmd=='check' else build(args),
                         ensure_ascii=False, indent=2))
    except (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError,
            plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        sys.exit(f'Clockology: {error}')
