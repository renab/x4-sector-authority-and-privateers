"""Read-only X4 reward report. Pass a baseline and a later .xml.gz from the same campaign."""
import gzip
import re
import sys
from decimal import Decimal
from pathlib import Path
from xml.etree import ElementTree as ET
from collections import Counter

def inspect(path, baseline=None):
    with gzip.open(path) as stream:
        data = stream.read()
    game = ET.fromstring(re.search(rb'<game [^>]+>', data)[0].rstrip(b'/>') + b'/>')
    age = Decimal(game.get('time'))
    print(Path(path).name, age)
    player = ET.fromstring(re.search(rb'<faction id="player">.*?</faction>', data, re.S)[0])
    relations = {r.get('faction'): Decimal(r.get('relation','0')) for r in player.findall('./relations/relation')}
    if baseline:
        guid, start, old = baseline
        if guid != game.get('guid') or start > age:
            raise ValueError('Use chronological saves from the same campaign')
        print('Raw changes from all sources', {k: str(relations.get(k,0)-old.get(k,0)) for k in sorted(old.keys() | relations.keys()) if old.get(k,0)!=relations.get(k,0)})
    else:
        start = 0
    logs = [ET.fromstring(line) for line in re.findall(rb'<entry time="[^"]*" title="Sector (?:Authority|Defense) - [^>]+/>', data) if Decimal(line.split(b'"')[1].decode()) > start]
    print(dict(Counter(e.get('title') for e in logs)))
    for e in logs:
        if 'reputation earned' in e.get('title'):
            print(e.get('time'),e.get('text'))
    print('Consumer', next((name.decode() for name in [b'ProcessReports', b'RecognizeDefense'] if b'<cue ' in data and b'name="'+name+b'"' in data),'absent'))
    # Reference numbers are reused across types. Match the child structure too.
    tail = data[data.find(b'</logbook>'):] if b'</logbook>' in data else data
    def decode(node, depth=0):
        t, v = node.get('type'), node.get('value','0')
        if depth > 3 or t not in ('string','table','list'):
            return v
        prefix = b'<ref id="'+v.encode()+b'"'
        if t == 'string':
            m = re.search(prefix+rb' string="[^"]*"/>',tail)
            return ET.fromstring(m[0]).get('string') if m else '?'+v
        pos = tail.find(prefix+b'>\n<'+(b'key ' if t=='table' else b'value '))
        if pos == -1:
            return None
        children = ET.fromstring(tail[pos:tail.index(b'</ref>',pos)+6])
        if t == 'list':
            return [decode(n, depth+1) for n in children]
        return {decode(k,depth+1):decode(x,depth+1) for k,x in zip(children[::2],children[1::2])}
    for line in re.findall(rb'<value name="\$Renab(?:Submitted|Processed|RewardAudit|LastChange|LastUncredited|RewardsPending)"[^>]*?/>',tail):
        n = ET.fromstring(line)
        print(n.get('name'),decode(n))
    return game.get('guid'), age, relations

if __name__ == '__main__':
    if len(sys.argv)!=3:
        sys.exit('Usage: Check-Rewards.py baseline.xml.gz latest.xml.gz')
    inspect(sys.argv[2],inspect(sys.argv[1]))
