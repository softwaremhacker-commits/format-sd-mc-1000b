#!/usr/bin/env python3
"""Testes do Format SD MC 1000B: ROM B real em emulador Z80 +
CH376 simulado (FAT em memoria), programa carregado como no
TLOAD (bloco em $0100, entrada $0200, modo de jogo).
Teclas injetadas no breakpoint da rotina KEY ($C31B) com os
codigos crus do modo de jogo (ENTER=$5B, ESPACO=$5C, DEL=$5D).

Uso: ~/workspace/projects/mc1000-rom-analise/.venv/bin/python \
     tests/test_format_sd.py
"""
import os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
PL48 = os.path.expanduser('~/workspace/projects/pl48-incorporada')
sys.path.insert(0, PL48)
from test_inc import SessionSD  # noqa: E402

BIN = open(os.path.join(ROOT, 'format-sd.bin'), 'rb').read()
SYM = {}
for line in open(os.path.join(ROOT, 'format-sd.map')):
    m = re.match(r'(\w+)\s+= \$([0-9A-Fa-f]+)', line)
    if m:
        SYM[m.group(1)] = int(m.group(2), 16)

ok = tot = 0


def check(name, cond, extra=''):
    global ok, tot
    tot += 1
    ok += bool(cond)
    print(('OK  ' if cond else 'FAIL'), name, '' if cond else extra)


def patch_query(s, total_sectors=4096, free_sectors=400):
    """DISK_QUERY pequeno p/ a fase de zeros caber no teste."""
    orig = s.ch._command

    def cmd(c):
        if c == 0x3F:
            s.ch.cmd = c
            s.ch.data_in = bytearray()
            s.ch._pending_block = (
                total_sectors.to_bytes(4, 'little')
                + free_sectors.to_bytes(4, 'little') + bytes([3]))
            s.ch.int_status = 0x14 if s.ch.card else 0x82
            return
        orig(c)
    s.ch._command = cmd


def load(s, keys):
    for i, b in enumerate(BIN):
        s.wr(0x0100 + i, b)
    s.wr(0x0106, 0)             # modo de jogo
    s.keys = list(keys)
    s.m.sp = 0x0200
    s.m.pc = 0x0200
    r = s.run_until([SYM['menu_key']])
    assert r == SYM['menu_key'], (hex(r) if isinstance(r, int) else r)
    return s


def run_keys(s, keys, target=None):
    s.keys = list(keys)
    # PC parado no breakpoint menu_key: avancar 1 instrucao
    # senao run_until retorna sem executar nada.
    s.m.clear_breakpoint(SYM['menu_key'])
    s.m.step_over_breakpoint()
    target = target or SYM['menu_key']
    r = s.run_until([target], max_ticks=400_000_000)
    assert r == target, (hex(r) if isinstance(r, int) else r,
                         'pc=%04x' % s.m.pc, s.outstr()[-200:])
    return s


def fresh_program(files=None, keys=(), free_sectors=400, **kw):
    s = SessionSD(files=files, **kw)
    r, out, err = s.boot()
    assert r == 0xD88D, (r, out, err)
    patch_query(s, free_sectors=free_sectors)
    return load(s, keys)


def var8(s, name):
    return s.rd(SYM[name])


def var32(s, name):
    a = SYM[name]
    return int.from_bytes(s.mem(a, 4), 'little')


def render_preview(s, path):
    from PIL import Image
    vram = s.mem(0x8000, 6144)
    pal = [(0, 192, 0), (255, 255, 0), (0, 0, 255), (255, 0, 0)]
    img = Image.new('RGB', (128, 192))
    px = img.load()
    for y in range(192):
        for x in range(128):
            byte = vram[y * 32 + x // 4]
            px[x, y] = pal[(byte >> (6 - 2 * (x % 4))) & 3]
    img = img.resize((512, 768), Image.NEAREST)
    img.save(path)


FILES = {
    'PROG.BAS': b'10 PRINT "OLA"',
    'LEIAME.TXT': b'velho',
    'JOGOS/JOGO.BIN': b'\x00' * 100,
    'JOGOS/ATARI/FREEWAY.BIN': b'\x01' * 50,
    'DADOS/X.TXT': b'dados',
}
ENTER, SPACE, DEL = 0x5B, 0x5C, 0x5D


def main():
    # --- menu + preview + informacoes (nao apaga) ---
    s = fresh_program(files=dict(FILES))
    check('menu: cartao montado FAT32', var8(s, 'card_ok') == 1
          and var8(s, 'fat_type') == 3)
    render_preview(s, os.path.join(ROOT, 'preview.png'))
    vram = s.mem(0x8000, 6144)
    check('menu CG6 desenhado (VRAM nao uniforme)',
          len(set(vram)) >= 3, str(sorted(set(vram))))
    run_keys(s, [ord('1'), SPACE])
    check('informacoes: conta 5 arquivos/3 pastas',
          var32(s, 'cnt_files') == 5 and var32(s, 'cnt_dirs') == 3,
          (var32(s, 'cnt_files'), var32(s, 'cnt_dirs')))
    check('informacoes: nada apagado', set(s.ch.files) == set(FILES))

    # --- rapida cancelada (ENTER sem SIM) ---
    s = fresh_program(files=dict(FILES))
    run_keys(s, [ord('2'), ord('N'), ENTER])
    check('rapida cancelada: nada apagado',
          set(s.ch.files) == set(FILES))

    # --- rapida com SIM ---
    s = fresh_program(files=dict(FILES))
    run_keys(s, [ord('2'), ord('S'), ord('I'), ord('M'), ENTER, SPACE])
    check('rapida: arquivos e pastas apagados',
          s.ch.files == {} and s.ch.dirs == set(),
          (s.ch.files, s.ch.dirs))
    check('rapida: contadores 5 arq/3 pastas, 0 erros',
          var32(s, 'del_files') == 5 and var32(s, 'del_dirs') == 3
          and s.rd(SYM['err_count']) == 0,
          (var32(s, 'del_files'), var32(s, 'del_dirs')))

    # --- so estrutura (preserva conteudo) ---
    s = fresh_program(files={'PROG.BAS': b'x'})
    run_keys(s, [ord('6'), ord('S'), SPACE])
    check('estrutura: pastas criadas',
          {'BASIC', 'JOGOS', 'DADOS'} <= s.ch.dirs, s.ch.dirs)
    check('estrutura: LEIAME com credito, conteudo preservado',
          b'Preparado por Marcelo Coelho Silva'
          in bytes(s.ch.files.get('LEIAME.TXT', b''))
          and 'PROG.BAS' in s.ch.files)

    # --- rapida + estrutura ---
    s = fresh_program(files=dict(FILES))
    run_keys(s, [ord('5'), ord('S'), ord('I'), ord('M'), ENTER, SPACE])
    check('rapida+estrutura: so LEIAME e pastas vazias',
          set(s.ch.files) == {'LEIAME.TXT'}
          and s.ch.dirs == {'BASIC', 'JOGOS', 'DADOS'},
          (set(s.ch.files), s.ch.dirs))

    # --- completa + verificacao (400 setores livres = 200KB) ---
    s = fresh_program(files=dict(FILES), free_sectors=400)
    run_keys(s, [ord('4'), ord('S'), ord('I'), ord('M'), ENTER, SPACE])
    check('completa+verificacao: cartao vazio, sem temporarios',
          s.ch.files == {} and s.ch.dirs == set(),
          (set(s.ch.files), s.ch.dirs))
    check('completa+verificacao: 1 temporario, 0 erros',
          var8(s, 'zf_files') == 1 and s.rd(SYM['err_count']) == 0,
          (var8(s, 'zf_files'), s.rd(SYM['err_count'])))

    # --- lote grande: >32 arquivos por pasta ---
    many = {f'ARQ{i:02d}.TXT': b'x' for i in range(40)}
    many.update({f'PASTA/F{i:02d}.BIN': b'y' for i in range(35)})
    s = fresh_program(files=many)
    run_keys(s, [ord('2'), ord('S'), ord('I'), ord('M'), ENTER, SPACE])
    check('lote grande: 75 arquivos apagados em lotes de 32',
          s.ch.files == {} and s.ch.dirs == set()
          and var32(s, 'del_files') == 75,
          (len(s.ch.files), var32(s, 'del_files')))

    # --- sem cartao ---
    s = fresh_program(files={}, card=False)
    check('sem cartao: card_ok=0, chip presente',
          var8(s, 'card_ok') == 0 and var8(s, 'chip_ok') == 1)
    run_keys(s, [ord('2'), SPACE])
    check('sem cartao: opcao destrutiva nao roda',
          var8(s, 'card_ok') == 0)

    # --- sem chip ---
    s = fresh_program(files={}, present=False)
    check('sem chip: chip_ok=0', var8(s, 'chip_ok') == 0)

    # --- sair p/ o BASIC (reset frio) ---
    s = fresh_program(files=dict(FILES))
    run_keys(s, [ord('7')], target=0xD88D)
    check('sair: banner da ROM B de volta',
          'MC-1000B' in s.outstr(), repr(s.outstr()[-120:]))

    print(f'\n{ok}/{tot}')
    return 0 if ok == tot else 1


if __name__ == '__main__':
    sys.exit(main())
