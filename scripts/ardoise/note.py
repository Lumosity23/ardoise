#!/usr/bin/env python3
"""note.py : relit une note d'Ardoise sans l'app, et la remet dans l'ancien format.

  note.py voir <note.sbn2>...             ce qu'il y a dedans
  note.py ancien <note.sbn2> <sortie>     la même note, comme avant décembre 2026
  note.py tout-ancien <dossier>           toutes les notes d'un dossier, sur place

Le format est expliqué dans docs/FORMAT.md. Rien à installer : Python suffit.
"""
import os, struct, sys, uuid, zlib

MAGIE = b'ARDOISE\x01'
OPS = ['add', 'erase', 'restore']


# ----------------------------------------------------------------------- BSON
class Brut:
    """Un type rare de BSON, recopié tel quel."""
    def __init__(self, genre, octets): self.genre, self.octets = genre, octets


def lire_bson(d, i=0, liste=False):
    fin = i + struct.unpack_from('<i', d, i)[0]; i += 4; r = {}
    while d[i]:
        g = d[i]; j = d.index(0, i + 1); cle = d[i + 1:j].decode(); i = j + 1
        if g == 1: v, n = struct.unpack_from('<d', d, i)[0], 8
        elif g == 2: n = 4 + struct.unpack_from('<i', d, i)[0]; v = d[i + 4:i + n - 1].decode()
        elif g in (3, 4): v, f = lire_bson(d, i, g == 4); n = f - i
        elif g == 5: n = 5 + struct.unpack_from('<i', d, i)[0]; v = bytes(d[i + 5:i + n])
        elif g == 8: v, n = d[i] == 1, 1
        elif g == 10: v, n = None, 0
        elif g == 16: v, n = struct.unpack_from('<i', d, i)[0], 4
        elif g == 18: v, n = struct.unpack_from('<q', d, i)[0], 8
        elif g in (7, 9): n = 12 if g == 7 else 8; v = Brut(g, bytes(d[i:i + n]))
        else: raise ValueError(f'type BSON inconnu : {g}')
        r[cle] = v; i += n
    return (list(r.values()) if liste else r), fin


def bson(v):
    morceaux = []
    for cle, x in (enumerate(v) if isinstance(v, list) else v.items()):
        if isinstance(x, bool): g, o = 8, bytes([x])
        elif x is None: g, o = 10, b''
        elif isinstance(x, int): g, o = (16, struct.pack('<i', x)) if -2**31 <= x < 2**31 else (18, struct.pack('<q', x))
        elif isinstance(x, float): g, o = 1, struct.pack('<d', x)
        elif isinstance(x, str): t = x.encode() + b'\0'; g, o = 2, struct.pack('<i', len(t)) + t
        elif isinstance(x, bytes): g, o = 5, struct.pack('<iB', len(x), 0) + x
        elif isinstance(x, Brut): g, o = x.genre, x.octets
        else: g, o = 4 if isinstance(x, list) else 3, bson(x)
        morceaux.append(bytes([g]) + str(cle).encode() + b'\0' + o)
    corps = b''.join(morceaux)
    return struct.pack('<i', len(corps) + 5) + corps + b'\0'


# -------------------------------------------------------------------- Ardoise
class Lecteur:
    def __init__(self, d): self.d, self.i = d, 0
    def u8(self): self.i += 1; return self.d[self.i - 1]
    def nombre(self, f): v = struct.unpack_from(f, self.d, self.i)[0]; self.i += struct.calcsize(f); return v
    def u32(self): return self.nombre('<I')
    def octets(self, n): self.i += n; return self.d[self.i - n:self.i]
    def id(self): return str(uuid.UUID(bytes=self.octets(16))) if self.u8() == 0 else self.octets(self.u32()).decode()
    def bson(self): v, self.i = lire_bson(self.d, self.i); return v


def parts(d):
    """Les parties entières du fichier. Une partie coupée, et ce qui suit, ne compte pas."""
    i = len(MAGIE)
    while i + 12 <= len(d):
        n, somme = struct.unpack_from('<II', d, i); fin = i + 8 + n
        if n == 0 or fin + 4 > len(d) or struct.unpack_from('<I', d, fin)[0] != n: return
        contenu = d[i + 8:fin]
        if zlib.crc32(contenu) != somme: return
        yield contenu; i = fin + 4


def lire(d):
    """La note, comme dans l'ancien format, et le nombre de parties du fichier."""
    if not d.startswith(MAGIE): return lire_bson(d)[0], 0
    noms, styles, ops, sur, effaces, tete, n = [], [], [], {}, {}, None, 0
    for contenu in parts(d):
        premiere, n, attente, avant, r = n == 0, n + 1, {}, len(ops), Lecteur(contenu)
        while r.i < len(contenu):
            genre, taille = r.u8(), r.u32(); fin = r.i + taille
            while r.i < fin:
                if genre == 1: noms.append(r.octets(r.u32()).decode())
                elif genre == 2: styles.append(r.bson())
                elif genre == 3:
                    f, page = r.u8(), r.u32()
                    if f & 1: t = r.bson()
                    else:
                        style, ident, nb = styles[r.u32()], r.id(), r.u32(); large = 12 if f & 2 else 8; brut = r.octets(nb * large)
                        points = [brut[k:k + large] for k in range(0, len(brut), large)]
                        if f & 2: points = [p if struct.unpack_from('<f', p, 8)[0] == struct.unpack_from('<f', p, 8)[0] else p[:8] for p in points]
                        t = {'id': ident, 'p': points, 'i': page if f & 4 else 0, **style}
                    if not premiere: attente[t['id']] = t
                    elif f & 4: effaces[t['id']] = t
                    else: sur.setdefault(noms[page], []).append(t)
                elif genre == 4:
                    f = r.u8()
                    if f & 1: ops.append(r.bson()); continue
                    t, app, page = r.nombre('<q'), noms[r.u32()], r.nombre('<i')
                    op = {'id': r.id(), 't': t, 'd': app, 'o': OPS[f >> 4], 's': r.id(), 'p': page}
                    if f & 2: op['g'] = noms[r.u32()]
                    ops.append(op)
                elif genre == 5: tete = r.bson()
                else: r.i = fin
        if premiere: continue
        for op in ops[avant:]:
            s, page = op['s'], op.get('g')
            if op['o'] != 'erase':
                t = attente.pop(s, None) or effaces.pop(s, None)
                if t: sur.setdefault(page or '', []).append(t)
                continue
            for traits in [sur.get(page, [])] + list(sur.values()):
                k = next((k for k in reversed(range(len(traits))) if traits[k]['id'] == s), None)
                if k is not None: effaces[s] = traits.pop(k); break
        effaces.update(attente)
    if tete is None: raise ValueError('aucune partie entière')
    pages = tete.get('z', [])
    for nom, traits in sur.items():
        if not traits: continue
        page = next((p for p in pages if p.get('pid') == nom), None)
        if page is None:
            if nom.startswith('t:'):
                x, y = map(int, nom.split(':')[1:]); page = {'pid': nom, 'w': 1000.0, 'h': 1000.0, 'x': x, 'y': y}; pages.append(page)
            elif pages: page = pages[-1]
            else: page = {'pid': nom}; pages.append(page)
        page['s'] = page.get('s', []) + traits
    for k, page in enumerate(pages):
        page.pop('n', None)
        for t in page.get('s', []): t['i'] = k
    if pages: tete['z'] = pages
    if effaces: tete['e'] = list(effaces.values())
    if ops: tete['j'] = ops
    return tete, n


def remettre(source, sortie):
    with open(source, 'rb') as f: d = f.read()
    note, n = lire(d)
    if n == 0 and source == sortie: return False
    with open(sortie + '.part', 'wb') as f: f.write(bson(note)); f.flush(); os.fsync(f.fileno())
    os.replace(sortie + '.part', sortie)
    return True


def main(a):
    if len(a) >= 2 and a[0] == 'voir':
        for f in a[1:]:
            with open(f, 'rb') as o: d = o.read()
            note, n = lire(d); pages = note.get('z', [])
            print(f"{f}\n  {'format Ardoise, %d parties' % n if n else 'ancien format (BSON)'}, {len(d) / 1e6:.2f} Mo\n"
                  f"  {len(pages)} pages, {sum(len(p.get('s') or []) for p in pages)} traits, {len(note.get('e') or [])} effacés, {len(note.get('j') or [])} opérations")
    elif len(a) == 3 and a[0] == 'ancien': remettre(a[1], a[2])
    elif len(a) == 2 and a[0] == 'tout-ancien':
        faits = rates = 0
        for d, _, fichiers in os.walk(a[1]):
            for f in sorted(fichiers):
                if not f.endswith('.sbn2'): continue
                chemin = os.path.join(d, f)
                try: faits += remettre(chemin, chemin)
                except Exception as e: rates += 1; print(f'✗ {chemin} : {e}', file=sys.stderr)
        print(f'{faits} notes remises dans l’ancien format, {rates} illisibles.')
        return 1 if rates else 0
    else: print(__doc__); return 2


if __name__ == '__main__': sys.exit(main(sys.argv[1:]))
