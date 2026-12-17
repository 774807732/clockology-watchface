#!/usr/bin/env python3
"""Create rounded-rectangle date labels and matching pointer fonts. Requires fontTools."""
import argparse
import json
import math
from pathlib import Path
import re
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString

PT = 960 / 199
HEIGHT = 242 * PT
SIZE = 195


def locations(inset, radius):
    """Start at 31 (noon), proceed clockwise by equal perimeter distance."""
    a, b, r = 480-radius, HEIGHT/2-radius, radius-inset
    q = math.pi*r/2
    for day in range(1,32):
        n = day if day <= 15 else day-31
        sign = -1 if n < 0 else 1
        u = abs(n) * 4*(a+b+q)/31
        if u <= a:
            x,y,t = u,-b-r,0
        elif u <= a+q:
            t = (u-a)/r
            x,y = a+r*math.sin(t),-b-r*math.cos(t)
        elif u <= a+q+2*b:
            x,y,t = a+r,u-a-q-b,math.pi/2
        elif u <= a+2*q+2*b:
            t = math.pi/2+(u-a-q-2*b)/r
            x,y = a+r*math.sin(t),b-r*math.cos(t)
        else:
            x,y,t = 2*(a+q+b)-u,b+r,math.pi
        x,t = x*sign,t*sign
        phi = math.atan2(x,-y)
        width = 15.1 if day<10 else 24.9 if '1' in str(day) else 32.3
        gap = 7.2+width*abs(math.sin(phi-t))+18.8*abs(math.cos(phi-t))
        yield dict(day=day,x=x,y=y,rotation=t+(math.pi if abs(t)>1.665 else 0),
                   angle=phi,length=math.hypot(x,y)-gap)


def outline(loc, offset):
    a,L = loc['angle'],loc['length']
    s,c = math.sin(a),math.cos(a)
    if (loc['y']<0)==(offset<0):
        blade = [(-4.8,0),(-3.8,L-38),(-15,L-42),(0,L),(15,L-42),(3.8,L-38),(4.8,0)]
        path = [(x*c+y*s,x*s-y*c) for x,y in blade]
    else:
        path = [(-2,-2),(2,-2),(2,2),(-2,2)]  # Hidden behind the hub
    pen = TTGlyphPen(None)
    for i,(x,y) in enumerate(path):
        px = round(1000+2000*x/(SIZE*PT))
        py = round(600-2000*(y-offset*PT)/(SIZE*PT))
        if not (0 < px < 2000 and -400 < py < 1600):
            raise ValueError('Pointer exceeds the text run. Increase the date inset.')
        (pen.moveTo if i==0 else pen.lineTo)((px,py))
    pen.closePath()
    return pen.glyph()


def pointer_font(directory, name, positions, y):
    fb=FontBuilder(2000,isTTF=True)
    cmap={base+i:'d'+str(i) for base in (48,0x660,0x6f0,0xff10) for i in range(10)}
    glyphs={k:TTGlyphPen(None).glyph() for k in ['.notdef']+list(dict.fromkeys(cmap.values()))}
    rules=[]
    for point in positions:
        day=point['day']
        key='date'+str(day)
        glyphs[key]=outline(point,y)
        rules.append(f'sub d{day//10} d{day%10} by {key};')
    fb.setupGlyphOrder(list(glyphs))
    fb.setupCharacterMap(cmap)
    fb.setupGlyf(glyphs)
    fb.setupHorizontalMetrics({k:(2000 if k.startswith('date') else 0,getattr(g,'xMin',0))
                               for k,g in glyphs.items()})
    fb.setupHorizontalHeader(ascent=1600,descent=-400,lineGap=0)
    fb.setupNameTable(dict(familyName=name,styleName='Regular',uniqueFontIdentifier=name+' 1',
                           fullName=name,psName=name,version='Version 1.00'))
    fb.setupOS2(sTypoAscender=1600,sTypoDescender=-400,sTypoLineGap=0,usWinAscent=1600,
                usWinDescent=400,fsType=0,fsSelection=0x40)
    fb.setupPost()
    fb.setupMaxp()
    features = ('languagesystem DFLT dflt; languagesystem latn dflt; lookup Pair {'
                + ' '.join(rules) + '} Pair; feature ccmp {lookup Pair;} ccmp; '
                'feature rlig {lookup Pair;} rlig;')
    addOpenTypeFeaturesFromString(fb.font,features)
    fb.save(directory/(name+'.ttf'))


if __name__ == '__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('directory',type=Path)
    p.add_argument('--prefix',default='Meridian')
    p.add_argument('--radius',default=212,type=float)
    p.add_argument('--inset',default=38,type=float)
    opt=p.parse_args()
    if not (30<=opt.inset<opt.radius<=480 and re.fullmatch('[A-Za-z][A-Za-z0-9]{0,31}',opt.prefix)):
        p.error('Use 30 <= inset < radius <= 480 and a short ASCII font prefix.')
    points=list(locations(opt.inset,opt.radius))
    opt.directory.mkdir(parents=True,exist_ok=False)
    layers=[]
    for suffix,shift in [('North',-15),('South',15)]:
        name=opt.prefix+suffix
        pointer_font(opt.directory,name,points,shift)
        layers.append(dict(type='date',file=name+'.ttf',label='Date '+suffix,font=name,
                           format='dd',size=SIZE,y=shift,color='#B23925FF',shadow=True))
    (opt.directory/'ring.json').write_text(json.dumps(dict(points=points,layers=layers),indent=2))
