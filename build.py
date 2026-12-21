#!/usr/bin/env python3
"""Build do Format SD MC 1000B.

Gera:
  format-sd.bin        bloco cru org $0100 (TLOAD)
  FORMATSD.BIN         bloco c/ cabecalho p/ o cartao SD
                       (TLOAD "FORMATSD.BIN" na ROM B)
  format-sd.cas        fita CAS (TLOAD)
  format-sd.wav        fita WAV velocidade normal (hardware)
  format-sd-fast.wav   fita WAV rapida (emulador)
  format-sd-mc1000b.zip pacote completo

Requer o z88dk local dos projetos MC-1000 (z80asm + appmake).
"""
import os, re, shutil, subprocess, sys, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.expanduser(
    '~/workspace/projects/freeway-mc1000/tools/z88dk/bin')
ASM = os.path.join(TOOLS, 'z88dk-z80asm')
APP = os.path.join(TOOLS, 'z88dk-appmake')


def run(*args):
    print('+', ' '.join(args))
    subprocess.run(args, check=True, cwd=HERE)


def main():
    run(ASM, '-b', '-l', '-m', '-s', '-o=format-sd.bin',
        'src/format-sd.asm')
    bin_data = open(os.path.join(HERE, 'format-sd.bin'), 'rb').read()
    end = 0x0100 + len(bin_data)
    assert end < 0x4000, hex(end)
    # arquivo p/ o SD: cabecalho inicio/fim + bloco (formato TSAVE)
    sd = bytes([0x00, 0x01, end & 0xFF, end >> 8]) + bin_data
    open(os.path.join(HERE, 'FORMATSD.BIN'), 'wb').write(sd)
    run(APP, '+mc', '-b', 'format-sd.bin', '--org', '256',
        '--blockname', 'FORMATSD', '--audio', '-o', 'format-sd.cas')
    run(APP, '+mc', '-b', 'format-sd.bin', '--org', '256',
        '--blockname', 'FORMATSD', '--audio', '--fast',
        '-o', 'format-sd-fast.cas')
    os.remove(os.path.join(HERE, 'format-sd-fast.cas'))
    files = ['format-sd.bin', 'FORMATSD.BIN', 'format-sd.cas',
             'format-sd.wav', 'format-sd-fast.wav', 'preview.png',
             'preview-confirmacao.png', 'preview-informacoes.png',
             'README.md', 'MANUAL.md', 'src/format-sd.asm',
             'build.py', 'tests/test_format_sd.py',
             'tests/render_previews.py']
    with zipfile.ZipFile(os.path.join(HERE, 'format-sd-mc1000b.zip'),
                         'w', zipfile.ZIP_DEFLATED) as z:
        for f in files:
            if os.path.exists(os.path.join(HERE, f)):
                z.write(os.path.join(HERE, f), f)
    for f in files + ['format-sd-mc1000b.zip']:
        p = os.path.join(HERE, f)
        if os.path.exists(p):
            print(f'{f}: {os.path.getsize(p)} bytes')
    print(f'bloco $0100-${end - 1:04X} ({len(bin_data)} bytes)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
