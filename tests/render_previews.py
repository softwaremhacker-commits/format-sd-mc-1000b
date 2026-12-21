#!/usr/bin/env python3
"""Renderiza as telas CG6 (preview*.png) a partir da VRAM."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_format_sd import (fresh_program, render_preview, run_keys,
                            SYM, FILES, ENTER, SPACE, ROOT)

# menu com cartao realista (8GB)
s = fresh_program(files=dict(FILES), free_sectors=16000000)
# patch_query usa total 4096; refaz com total grande
s2 = fresh_program(files=dict(FILES))
import test_format_sd as t
orig_patch = t.patch_query
s = t.SessionSD(files=dict(FILES))
r, out, err = s.boot()
t.patch_query(s, total_sectors=16777216, free_sectors=16000000)
t.load(s, [])
render_preview(s, os.path.join(ROOT, 'preview.png'))

# confirmacao da completa (opcao 3)
run_keys(s, [ord('3')], target=SYM['cs_input_loop'])
render_preview(s, os.path.join(ROOT, 'preview-confirmacao.png'))

# informacoes
s = t.SessionSD(files=dict(FILES))
r, out, err = s.boot()
t.patch_query(s, total_sectors=16777216, free_sectors=16000000)
t.load(s, [])
run_keys(s, [ord('1')], target=SYM['info_wait'])
render_preview(s, os.path.join(ROOT, 'preview-informacoes.png'))
print('previews ok')
