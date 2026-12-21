; ============================================================
; FORMAT SD - MC 1000B
; Utilitario de formatacao logica de cartao SD para o CCE
; MC-1000 com expansao PL48 (ROM MC-1000B + CH376S).
;
; Assembly Z80 puro. Carregado com TLOAD (fita) ou com
; TLOAD "FORMATSD.BIN" (cartao): bloco em $0100, entrada em
; $0200, modo de jogo (gaming mode), como os jogos.
; Interface grafica em CG6 (128x192, 4 cores), texto 32x24
; com fonte 3x5 propria, navegacao pelo teclado (rotina KEY
; da ROM: teclado nativo e PS/2 da ROM B).
;
; LIMITE DO HARDWARE (declarado na tela e no manual): o
; CH376S nao tem comando de formatacao e a escrita crua de
; setor nao vale para SD (so para USB) - datasheet CH376DS1.
; Logo, este programa NAO cria particao nem sistema FAT novo:
; ele formata logicamente um cartao ja em FAT12/16/32
; (apaga tudo, opcionalmente zera o espaco livre, verifica e
; recria a estrutura de pastas). Cartao virgem, exFAT ou
; corrompido precisa da primeira formatacao FAT no PC.
;
; Preparado por Marcelo Coelho Silva
; ============================================================

; ---------- constantes de hardware ----------
CHDAT   equ $08                 ; CH376S: dados
CHCMD   equ $09                 ; CH376S: comando/status
PORT80  equ $80                 ; MC6847 + banco VRAM
VRAM    equ $8000               ; CG6: 128x192, 32 bytes/linha
ROM_KEY equ $C006               ; KEY: espera apertar e soltar
ROM_KEYQ equ $C009              ; KEY?: nao bloqueia
ROM_COLD equ $C000              ; reset frio p/ o BASIC

; cores CG6 paleta 1 (CSS=0): 0 verde 1 amarelo 2 azul 3 vermelho
COL_VERDE   equ 0
COL_AMARELO equ 1
COL_AZUL    equ 2
COL_VERM    equ 3

BATCHBUF equ $4000              ; quadros de lote por nivel
BATCH_ENT equ 32                ; entradas por lote
BATCH_REC equ 13                ; nome 8.3 (12) + atributo (1)
BATCH_FRAME equ BATCH_ENT*BATCH_REC   ; 416 bytes/nivel
MAX_DEPTH equ 12
READBUF equ $5400               ; bloco de leitura (256 B)
ZEROBUF equ $5500               ; bloco de zeros (256 B)

        org $0100
; pagina do modo de jogo ($0100-$01FF): imagem inicial segura
        defs $0100,0
        ; entrada em $0200

; ============================================================
; entrada (TLOAD salta para ca, SP=$0200, EI)
; ============================================================
start:
        di                      ; sem IRQ de musica: polling puro
        ld sp,$3FF0
        ld a,$C9                ; JOB/JOBM = RET (hooks neutros)
        ld ($0120),a
        ld ($0130),a
        xor a
        ld ($012E),a            ; KEYSW
        ld ($011B),a            ; KEY0
        ld a,$3F
        ld ($0150),a            ; sombra AY reg 7: tons desligados
        ld b,8                  ; volumes AY = 0 (silencio)
        call ay_write0
        ld b,9
        call ay_write0
        ld b,10
        call ay_write0
        ld hl,ZEROBUF           ; bloco de zeros p/ escrita
        ld bc,256
        xor a
        call fill_mem
        ld a,$98                ; CG6, paleta 1, VRAM visivel
        out (PORT80),a
        ld ($00F5),a            ; sombra da porta $80
        xor a
        ld (sel),a
        call refresh_card       ; detecta chip/cartao + DISK_QUERY
        jp menu_loop

ay_write0:                      ; B=registrador AY, grava 0
        ld a,b
        out ($20),a
        xor a
        out ($60),a
        ret

fill_mem:                       ; HL=destino BC=qtd A=byte
        ld e,a
fm_lp:
        ld a,e
        ld (hl),a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,fm_lp
        ret

; ============================================================
; menu principal
; ============================================================
menu_loop:
        call draw_menu
menu_key:
        call read_key           ; A=codigo cru da tecla
        cp '1'
        jr c,menu_not_digit
        cp '8'
        jr nc,menu_not_digit
        sub '1'
        ld (sel),a
        jr menu_choose
menu_not_digit:
        cp $5C                  ; ESPACO cru: move a selecao
        jr z,menu_next
        cp ' '
        jr z,menu_next
        cp $5B                  ; ENTER cru
        jr z,menu_choose
        cp 13
        jr z,menu_choose
        cp 'R'                  ; reler cartao
        jr nz,menu_key
        call refresh_card
        jr menu_loop
menu_next:
        ld a,(sel)
        inc a
        cp 7
        jr c,menu_next_ok
        xor a
menu_next_ok:
        ld (sel),a
        jr menu_loop
menu_choose:
        ld a,(sel)
        cp 6
        jr z,do_exit            ; 7 SAIR
        cp 0
        jr z,do_info            ; 1 INFORMACOES (nao apaga)
        ; opcoes 2..6 exigem cartao montado
        ld a,(card_ok)
        or a
        jr nz,menu_confirm
        call draw_no_card
        call read_key
        call refresh_card
        jr menu_loop
menu_confirm:
        call confirm_screen     ; carry = cancelado
        jr c,menu_loop
        call run_option
        call refresh_card
        jr menu_loop

do_exit:
        jp ROM_COLD             ; reset frio: BASIC da ROM B

do_info:
        call info_screen
        jr menu_loop

; flags da opcao escolhida: opt_del/opt_zero/opt_verify/opt_struct
run_option:
        xor a
        ld (opt_del),a
        ld (opt_zero),a
        ld (opt_verify),a
        ld (opt_struct),a
        ld (cancelled),a
        ld (err_count),a
        ld (err_count+1),a
        ld hl,0
        ld (del_files),hl
        ld (del_files+2),hl
        ld (del_dirs),hl
        ld (del_dirs+2),hl
        ld a,(sel)
        cp 1                    ; 2 RAPIDA
        jr z,ro_del
        cp 2                    ; 3 COMPLETA
        jr z,ro_zero
        cp 3                    ; 4 COMPLETA+VERIFICACAO
        jr z,ro_verify
        cp 4                    ; 5 RAPIDA+ESTRUTURA
        jr z,ro_del_struct
        ; 6 SO ESTRUTURA
        ld a,1
        ld (opt_struct),a
        jr ro_go
ro_del:
        ld a,1
        ld (opt_del),a
        jr ro_go
ro_zero:
        ld a,1
        ld (opt_del),a
        ld (opt_zero),a
        jr ro_go
ro_verify:
        ld a,1
        ld (opt_del),a
        ld (opt_zero),a
        ld (opt_verify),a
        jr ro_go
ro_del_struct:
        ld a,1
        ld (opt_del),a
        ld (opt_struct),a
ro_go:
        call progress_screen
        ld a,(opt_del)
        or a
        jr z,ro_struct_phase
        ld hl,str_phase_del
        call set_phase
        xor a
        ld (pathbuf),a          ; raiz
        ld (depth),a
        call delete_dir
        jr c,ro_error
        ld a,(cancelled)
        or a
        jr nz,ro_cancelled
ro_struct_phase:
        ld a,(opt_zero)
        or a
        jr z,ro_struct_only
        call zero_fill          ; inclui verificacao se pedida
        jr c,ro_error
        ld a,(cancelled)
        or a
        jr nz,ro_cancelled
ro_struct_only:
        ld a,(opt_struct)
        or a
        jr z,ro_done
        ld hl,str_phase_struct
        call set_phase
        call make_structure
        jr c,ro_error
ro_done:
        call done_screen
        ret
ro_cancelled:
        call cancelled_screen
        ret
ro_error:
        call error_screen
        ret

; ============================================================
; teclado (rotinas da ROM; codigo cru do modo de jogo)
; ============================================================
read_key:                       ; A=tecla (maiuscula normalizada)
        call ROM_KEY
        cp 'a'
        ret c
        cp 'z'+1
        ret nc
        sub 32
        ret

poll_cancel:                    ; C ou CTRL-C marca cancelled
        call ROM_KEYQ
        or a
        ret z
        ld a,($011C)            ; KEY0_COPY
        cp 'a'
        jr c,pc_norm
        cp 'z'+1
        jr nc,pc_norm
        sub 32
pc_norm:
        cp 'C'
        jr z,pc_yes
        cp 3
        ret nz
pc_yes:
        ld a,1
        ld (cancelled),a
        ret

; ============================================================
; texto CG6: celula 4x8, fonte 3x5, 32 colunas x 24 linhas
; ============================================================
set_colors:                     ; A=frente B=fundo (0..3)
        ld (txt_fg),a
        ld a,b
        ld (txt_bg),a
        ret

color_byte:                     ; A=cor -> A=byte 4 pixels da cor
        ld hl,color_bytes
        ld e,a
        ld d,0
        add hl,de
        ld a,(hl)
        ret
color_bytes: defb $00,$55,$AA,$FF

clear_screen:                   ; A=cor de fundo
        call color_byte
        ld hl,VRAM
        ld bc,6144
        jp fill_mem

fill_text_row:                  ; B=linha A=cor de fundo
        push bc
        call color_byte
        pop bc
        ld h,b
        ld l,0                  ; HL=linha*256
        ld de,VRAM
        add hl,de
        ld bc,256
        jp fill_mem

print_at:                       ; B=linha C=coluna HL=texto
        ld a,b
        ld (txt_row),a
        ld a,c
        ld (txt_col),a
        jp print_str

print_str:                      ; HL=texto terminado em 0
        ld a,(hl)
        or a
        ret z
        inc hl
        cp 10
        jr z,ps_newline
        push hl
        call put_char
        pop hl
        jr print_str
ps_newline:
        ld hl,txt_row
        inc (hl)
        xor a
        ld (txt_col),a
        jr print_str

put_char:                       ; A=caractere em txt_row/txt_col
        ld (pc_char),a
        ld a,(txt_col)
        cp 32
        jr nc,pc_advance        ; fora da tela: so avanca
        call draw_char
pc_advance:
        ld hl,txt_col
        inc (hl)
        ret

; desenha pc_char na celula txt_row/txt_col com txt_fg/txt_bg
draw_char:
        ; acha o glifo: indice no charset
        ld hl,charset
        ld b,0
dc_find:
        ld a,(hl)
        or a
        jr z,dc_space           ; desconhecido vira espaco
        ld a,(pc_char)
        cp (hl)
        jr z,dc_found
        inc hl
        inc b
        jr dc_find
dc_space:
        ld b,0
dc_found:
        ld l,b                  ; HL=font + indice*5
        ld h,0
        ld e,l
        ld d,h
        add hl,hl
        add hl,hl
        add hl,de
        ld de,font
        add hl,de
        ld (dc_glyph),hl
        ld a,(txt_bg)
        call color_byte
        ld (dc_bgbyte),a
        ld a,(txt_fg)           ; frente deslocada p/ 3 posicoes
        ld b,a
        add a,a
        add a,a
        add a,a
        add a,a
        add a,a
        add a,a
        ld (dc_fg0),a           ; fg<<6
        ld a,b
        add a,a
        add a,a
        add a,a
        add a,a
        ld (dc_fg1),a           ; fg<<4
        ld a,b
        add a,a
        add a,a
        ld (dc_fg2),a           ; fg<<2
        ld a,(txt_row)          ; DE=VRAM+linha*256+coluna+32
        add a,$80
        ld d,a
        ld a,(txt_col)
        ld e,a
        ld hl,32
        add hl,de
        ex de,hl                ; DE=destino (1a linha do glifo)
        ld hl,(dc_glyph)
        ld b,5
dc_row:
        push bc
        push hl
        push de
        ld a,(dc_bgbyte)
        ld c,a                  ; C=byte montado
        ld a,(hl)               ; bits 2,1,0 = pixels
        bit 2,a
        jr z,dc_p1
        ld a,c
        and $3F
        ld c,a
        ld a,(dc_fg0)
        or c
        ld c,a
dc_p1:
        pop de
        pop hl
        push hl
        push de
        ld a,(hl)
        bit 1,a
        jr z,dc_p2
        ld a,c
        and $CF
        ld c,a
        ld a,(dc_fg1)
        or c
        ld c,a
dc_p2:
        pop de
        pop hl
        push hl
        push de
        ld a,(hl)
        bit 0,a
        jr z,dc_store
        ld a,c
        and $F3
        ld c,a
        ld a,(dc_fg2)
        or c
        ld c,a
dc_store:
        pop de
        ld a,c
        ld (de),a
        ld hl,32
        add hl,de
        ex de,hl
        pop hl
        inc hl
        pop bc
        djnz dc_row
        ret

; ============================================================
; montagem de linha dinamica (linebuf) e numeros
; ============================================================
buf_reset:
        ld hl,linebuf
        ld (buf_ptr),hl
        xor a
        ld (hl),a
        ret

append_char:                    ; A=caractere
        ld hl,(buf_ptr)
        ld (hl),a
        inc hl
        ld (buf_ptr),hl
        xor a
        ld (hl),a
        ret

append_str:                     ; HL=texto
        ld a,(hl)
        or a
        ret z
        inc hl
        push hl
        call append_char
        pop hl
        jr append_str

append_u16:                     ; HL=valor
        ld (num32),hl
        xor a
        ld (num32+2),a
        ld (num32+3),a
        jp append_u32_num

append_u32:                     ; HL=ponteiro p/ valor 32 bits LE
        ld de,num32
        ld bc,4
        ldir
append_u32_num:
        ld hl,numbuf+12
        xor a
        ld (hl),a
        ld b,0                  ; digitos
au32_loop:
        ld hl,10
        ld (div_divisor),hl
        push bc                 ; B=digitos (div32_16 destroi B)
        call div32_16           ; num32/=10, HL=resto
        pop bc
        ld a,l
        add a,'0'
        ld hl,numbuf+12
        ld e,b
        ld d,0
        or a
        sbc hl,de
        dec hl
        ld (hl),a
        inc b
        ld a,(num32)
        ld hl,num32+1
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr nz,au32_loop
        ld hl,numbuf+12
        ld e,b
        ld d,0
        or a
        sbc hl,de
        jp append_str

append_hex8:                    ; A=byte -> 2 digitos hex
        push af
        rrca
        rrca
        rrca
        rrca
        call ah_digit
        pop af
ah_digit:
        and $0F
        cp 10
        jr c,ah_num
        add a,'A'-10
        jp append_char
ah_num:
        add a,'0'
        jp append_char

; num32 /= div_divisor (16 bits); HL=resto; quociente em num32
div32_16:
        xor a
        ld (div_rem),a
        ld (div_rem+1),a
        ld b,32
        ld de,(div_divisor)
d32_loop:
        push bc
        push de
        ; desloca num32 p/ esquerda; carry final = bit 31
        ld hl,num32
        sla (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        ld hl,(div_rem)
        adc hl,hl               ; resto=(resto<<1)+carry
        ld (div_rem),hl
        or a
        sbc hl,de
        jr c,d32_keep
        ld (div_rem),hl         ; resto-=divisor, quociente bit=1
        ld hl,num32
        inc (hl)                ; bit0 do quociente (deslocado)
d32_keep:
        pop de
        pop bc
        djnz d32_loop
        ld hl,(div_rem)
        ret

; divisao 16/16: HL/=DE, resto em HL tambem? (usa div32_16)
div16:                          ; HL=valor DE=divisor -> HL=quoc.
        ld (num32),hl
        xor a
        ld (num32+2),a
        ld (num32+3),a
        ld (div_divisor),de
        xor a
        ld (div_rem),a
        ld (div_rem+1),a
        call div32_16
        ld hl,(num32)
        ret

; ============================================================
; cabecalho comum e linha do cartao
; ============================================================
draw_header:
        ld a,COL_AZUL
        call clear_screen
        ld b,0
        ld a,COL_VERM
        call fill_text_row
        ld a,COL_AMARELO
        ld b,COL_VERM
        call set_colors
        ld b,0
        ld c,6
        ld hl,str_title
        call print_at
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        ld b,1
        ld c,4
        ld hl,str_subtitle
        call print_at
        call draw_card_line
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        ld b,3
        ld c,0
        ld hl,str_sep
        call print_at
        ret

draw_card_line:
        call buf_reset
        ld a,(chip_ok)
        or a
        jr nz,dcl_chip
        ld hl,str_no_chip
        call append_str
        jr dcl_print
dcl_chip:
        ld a,(card_ok)
        or a
        jr nz,dcl_ok
        ld hl,str_no_card
        call append_str
        ld a,(mount_err)
        call append_hex8
        jr dcl_print
dcl_ok:
        ld hl,str_fat
        call append_str
        ld a,(fat_type)
        add a,'0'
        call append_char
        ld a,' '
        call append_char
        ld hl,(total_mb)
        call append_u16
        ld hl,str_mb_free
        call append_str
        ld hl,(free_mb)
        call append_u16
        ld hl,str_mb
        call append_str
dcl_print:
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,2
        ld c,0
        ld hl,linebuf
        jp print_at

; ============================================================
; telas
; ============================================================
draw_menu:
        call draw_header
        ld b,0                  ; itens nas linhas 5..11
dm_item:
        push bc
        ld a,b
        add a,5
        ld (dm_row),a
        ld a,(sel)
        cp b
        ld a,COL_AZUL
        jr nz,dm_bg
        ld a,COL_VERM
dm_bg:
        ld (dm_bgcol),a
        ld a,(dm_row)
        ld b,a
        ld a,(dm_bgcol)
        call fill_text_row
        ld a,COL_AMARELO
        ld a,(dm_bgcol)
        ld b,a
        ld a,COL_AMARELO
        call set_colors
        pop bc
        push bc
        ld hl,menu_items
        ld a,b
        add a,a
        ld e,a
        ld d,0
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        ld a,(dm_row)
        ld b,a
        ld c,1
        call print_at
        pop bc
        inc b
        ld a,b
        cp 7
        jr nz,dm_item
        ; descricao da opcao (linhas 13..16)
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,0
dm_desc:
        push bc
        ld hl,desc_lines
        ld a,(sel)
        add a,a
        add a,a
        add a,b                 ; sel*4+linha
        add a,a
        ld e,a
        ld d,0
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        ld a,b
        add a,13
        ld b,a
        ld c,0
        call print_at
        pop bc
        inc b
        ld a,b
        cp 4
        jr nz,dm_desc
        ; faixa de atencao p/ opcoes destrutivas (sel 1..4)
        ld a,(sel)
        or a
        jr z,dm_no_warn
        cp 5
        jr nc,dm_no_warn
        ld b,18
        ld a,COL_VERM
        call fill_text_row
        ld a,COL_AMARELO
        ld b,COL_VERM
        call set_colors
        ld b,18
        ld c,1
        ld hl,str_warn
        call print_at
dm_no_warn:
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        ld b,20
        ld c,0
        ld hl,str_limit1
        call print_at
        ld b,21
        ld c,0
        ld hl,str_limit2
        call print_at
        ld b,23
        ld c,0
        ld hl,str_footer
        call print_at
        ret

draw_no_card:
        call draw_header
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,6
        ld c,0
        ld hl,str_nc1
        call print_at
        ld b,8
        ld c,0
        ld hl,str_nc2
        call print_at
        ld b,9
        ld c,0
        ld hl,str_nc3
        call print_at
        ld b,11
        ld c,0
        ld hl,str_nc4
        call print_at
        ld b,12
        ld c,0
        ld hl,str_nc5
        call print_at
        ld b,14
        ld c,0
        ld hl,str_nc6
        call print_at
        ld b,15
        ld c,0
        ld hl,str_nc7
        call print_at
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        ld b,23
        ld c,0
        ld hl,str_key_menu
        jp print_at

; confirmacao: carry=1 cancelado
confirm_screen:
        call draw_header
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld hl,menu_items
        ld a,(sel)
        add a,a
        ld e,a
        ld d,0
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        ld b,5
        ld c,1
        call print_at
        ld a,(sel)
        cp 5
        jp z,cs_struct          ; SO ESTRUTURA: S/N simples
        ld b,7
        ld a,COL_VERM
        call fill_text_row
        ld a,COL_AMARELO
        ld b,COL_VERM
        call set_colors
        ld b,7
        ld c,3
        ld hl,str_cs_warn
        call print_at
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,9
        ld c,0
        ld hl,str_cs1
        call print_at
        ld b,10
        ld c,0
        ld hl,str_cs2
        call print_at
        ld a,(sel)
        cp 2
        jr z,cs_zero_note
        cp 3
        jr nz,cs_self_note
cs_zero_note:
        ld b,12
        ld c,0
        ld hl,str_cs_zero
        call print_at
        call draw_time_estimate ; linha 13
cs_self_note:
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        ld b,15
        ld c,0
        ld hl,str_cs_self1
        call print_at
        ld b,16
        ld c,0
        ld hl,str_cs_self2
        call print_at
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,18
        ld c,0
        ld hl,str_cs_type
        call print_at
        ld b,20
        ld c,0
        ld hl,str_cs_cancel
        call print_at
        ; entrada da palavra SIM
        xor a
        ld (input_len),a
        ld (input_buf),a
cs_input_loop:
        call draw_input
        call read_key
        cp $5B
        jr z,cs_enter
        cp 13
        jr z,cs_enter
        cp $5D                  ; DEL cru
        jr z,cs_del
        cp 127
        jr z,cs_del
        cp 'A'
        jr c,cs_input_loop
        cp 'Z'+1
        jr nc,cs_input_loop
        ld b,a
        ld a,(input_len)
        cp 8
        jr nc,cs_input_loop
        ld hl,input_buf
        ld e,a
        ld d,0
        add hl,de
        ld (hl),b
        inc hl
        xor a
        ld (hl),a
        ld hl,input_len
        inc (hl)
        jr cs_input_loop
cs_del:
        ld a,(input_len)
        or a
        jr z,cs_input_loop
        dec a
        ld (input_len),a
        ld hl,input_buf
        ld e,a
        ld d,0
        add hl,de
        xor a
        ld (hl),a
        jr cs_input_loop
cs_enter:
        ld hl,input_buf
        ld de,str_sim
cs_cmp:
        ld a,(de)
        cp (hl)
        jr nz,cs_cancel
        or a
        jr z,cs_ok
        inc hl
        inc de
        jr cs_cmp
cs_ok:
        or a                    ; carry=0 confirmado
        ret
cs_cancel:
        scf
        ret
cs_struct:
        ld b,8
        ld c,0
        ld hl,str_cs_struct1
        call print_at
        ld b,9
        ld c,0
        ld hl,str_cs_struct2
        call print_at
        ld b,11
        ld c,0
        ld hl,str_cs_sn
        call print_at
cs_sn_loop:
        call read_key
        cp 'S'
        jr z,cs_ok
        cp 'N'
        jr z,cs_cancel
        jr cs_sn_loop

draw_input:
        ld b,19
        ld a,COL_AZUL
        call fill_text_row
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        call buf_reset
        ld hl,str_prompt
        call append_str
        ld hl,input_buf
        call append_str
        ld a,'_'
        call append_char
        ld b,19
        ld c,0
        ld hl,linebuf
        jp print_at

draw_time_estimate:             ; linha 13: minutos = livreMB/6
        ld hl,(free_mb)
        ld de,6
        call div16              ; HL=minutos
        ld (est_min),hl
        call buf_reset
        ld hl,str_est
        call append_str
        ld hl,(est_min)
        ld de,120
        or a
        sbc hl,de
        jr c,dte_min
        ld hl,(est_min)
        ld de,60
        call div16              ; HL=horas (resto perde-se: aprox.)
        call append_u16
        ld hl,str_est_h
        call append_str
        jr dte_print
dte_min:
        ld hl,(est_min)
        call append_u16
        ld hl,str_est_min
        call append_str
dte_print:
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        ld b,13
        ld c,0
        ld hl,linebuf
        jp print_at

info_screen:
        ld a,(card_ok)
        or a
        jr nz,is_ok
        call draw_no_card
        call read_key
        call refresh_card
        ret
is_ok:
        call draw_header
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,5
        ld c,0
        ld hl,str_info_title
        call print_at
        call buf_reset
        ld hl,str_info_fat
        call append_str
        ld a,(fat_type)
        add a,'0'
        call append_char
        ld b,7
        ld c,0
        ld hl,linebuf
        call print_at
        call buf_reset
        ld hl,str_info_total
        call append_str
        ld hl,(total_mb)
        call append_u16
        ld hl,str_mb
        call append_str
        ld b,8
        ld c,0
        ld hl,linebuf
        call print_at
        call buf_reset
        ld hl,str_info_free
        call append_str
        ld hl,(free_mb)
        call append_u16
        ld hl,str_mb
        call append_str
        ld b,9
        ld c,0
        ld hl,linebuf
        call print_at
        call buf_reset
        ld hl,str_info_used
        call append_str
        ld hl,(total_mb)
        ld de,(free_mb)
        or a
        sbc hl,de
        call append_u16
        ld hl,str_mb
        call append_str
        ld b,10
        ld c,0
        ld hl,linebuf
        call print_at
        ld b,12
        ld c,0
        ld hl,str_info_counting
        call print_at
        xor a
        ld (err_count),a
        ld (err_count+1),a
        ld (cancelled),a
        ld hl,0
        ld (cnt_files),hl
        ld (cnt_files+2),hl
        ld (cnt_dirs),hl
        ld (cnt_dirs+2),hl
        ld (pathbuf),a
        ld (depth),a
        ld a,14
        ld (prog_name_row),a
        call count_dir
        ld b,14
        ld a,COL_AZUL
        call fill_text_row
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        call buf_reset
        ld hl,str_info_files
        call append_str
        ld hl,cnt_files
        call append_u32
        ld b,14
        ld c,0
        ld hl,linebuf
        call print_at
        call buf_reset
        ld hl,str_info_dirs
        call append_str
        ld hl,cnt_dirs
        call append_u32
        ld b,15
        ld c,0
        ld hl,linebuf
        call print_at
        call buf_reset
        ld hl,str_errors
        call append_str
        ld hl,(err_count)
        call append_u16
        ld b,16
        ld c,0
        ld hl,linebuf
        call print_at
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        ld b,18
        ld c,0
        ld hl,str_info_note1
        call print_at
        ld b,19
        ld c,0
        ld hl,str_info_note2
        call print_at
        ld b,23
        ld c,0
        ld hl,str_key_menu
        call print_at
info_wait:
        call read_key
        ret

progress_screen:
        call draw_header
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld hl,menu_items
        ld a,(sel)
        add a,a
        ld e,a
        ld d,0
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        ld b,5
        ld c,1
        call print_at
        ld a,10
        ld (prog_name_row),a
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        ld b,9
        ld c,0
        ld hl,str_current
        call print_at
        ld b,23
        ld c,0
        ld hl,str_cancel_hint
        call print_at
        call update_counters
        xor a
        call draw_bar
        ret

set_phase:                      ; HL=texto da fase (linha 7)
        push hl
        ld b,7
        ld a,COL_AZUL
        call fill_text_row
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        pop hl
        ld b,7
        ld c,0
        jp print_at

show_current:                   ; HL=nome/caminho (linha prog_name_row)
        push hl
        ld a,(prog_name_row)
        ld b,a
        ld a,COL_AZUL
        call fill_text_row
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        pop hl
        ld a,(prog_name_row)
        ld b,a
        ld c,0
        jp print_at

update_counters:
        call buf_reset
        ld hl,str_deleted
        call append_str
        ld hl,del_files
        call append_u32
        ld hl,str_del_files
        call append_str
        ld hl,del_dirs
        call append_u32
        ld hl,str_del_dirs
        call append_str
        ld b,12
        ld a,COL_AZUL
        call fill_text_row
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,12
        ld c,0
        ld hl,linebuf
        call print_at
        call buf_reset
        ld hl,str_errors
        call append_str
        ld hl,(err_count)
        call append_u16
        ld b,13
        ld a,COL_AZUL
        call fill_text_row
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,13
        ld c,0
        ld hl,linebuf
        jp print_at

draw_bar:                       ; A=celulas cheias 0..28 (linha 15)
        ld (bar_cells),a
        call buf_reset
        ld a,'['
        call append_char
        ld b,28
        ld a,(bar_cells)
        ld c,a
db_loop:
        ld a,c
        or a
        ld a,'-'
        jr z,db_put
        dec c
        ld a,'#'
db_put:
        push bc
        call append_char
        pop bc
        djnz db_loop
        ld a,']'
        call append_char
        ld b,15
        ld a,COL_AZUL
        call fill_text_row
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        ld b,15
        ld c,1
        ld hl,linebuf
        jp print_at

draw_percent:                   ; A=0..100 (linha 16)
        ld l,a
        ld h,0
        push hl
        call buf_reset
        pop hl
        call append_u16
        ld a,'%'
        call append_char
        ld b,16
        ld a,COL_AZUL
        call fill_text_row
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,16
        ld c,14
        ld hl,linebuf
        jp print_at

result_screen:                  ; HL=titulo, A=cor da faixa
        push hl
        push af
        call draw_header
        pop af
        ld b,6
        call fill_text_row
        ld a,(res_bg)
        ld b,a
        ld a,(res_fg)
        call set_colors
        pop hl
        ld b,6
        ld c,1
        call print_at
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        call update_counters
        ld a,COL_VERDE
        ld b,COL_AZUL
        call set_colors
        ld b,23
        ld c,0
        ld hl,str_key_menu
        call print_at
        ret

done_screen:
        ld a,COL_AZUL
        ld (res_fg),a
        ld a,COL_VERDE
        ld (res_bg),a
        ld hl,str_done
        ld a,COL_VERDE
        call result_screen
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,17
        ld c,0
        ld a,(opt_struct)
        or a
        jr z,ds_note
        ld hl,str_done_struct
        call print_at
ds_note:
        ld b,19
        ld c,0
        ld hl,str_done_note
        call print_at
        call read_key
        ret

cancelled_screen:
        ld a,COL_AMARELO
        ld (res_fg),a
        ld a,COL_VERM
        ld (res_bg),a
        ld hl,str_cancelled
        ld a,COL_VERM
        call result_screen
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        ld b,17
        ld c,0
        ld hl,str_cancelled_note
        call print_at
        call read_key
        ret

error_screen:
        ld a,COL_AMARELO
        ld (res_fg),a
        ld a,COL_VERM
        ld (res_bg),a
        ld hl,str_error
        ld a,COL_VERM
        call result_screen
        ld a,COL_AMARELO
        ld b,COL_AZUL
        call set_colors
        call buf_reset
        ld hl,str_error_code
        call append_str
        ld a,(last_err)
        call append_hex8
        ld b,17
        ld c,0
        ld hl,linebuf
        call print_at
        ld b,19
        ld c,0
        ld hl,str_error_note1
        call print_at
        ld b,20
        ld c,0
        ld hl,str_error_note2
        call print_at
        call read_key
        ret

; ============================================================
; primitivas CH376S ($08 dados, $09 comando/status, polling)
; convencao: carry=1 timeout; status do chip em A/last_err
; ============================================================
ch_data_in:                     ; A=byte, carry=timeout (busy)
        push bc
        ld bc,0
cdi_lp:
        in a,(CHCMD)
        and $10
        jr z,cdi_ok
        dec bc
        ld a,b
        or c
        jr nz,cdi_lp
        pop bc
        ld a,$FF
        ld (last_err),a
        scf
        ret
cdi_ok:
        pop bc
        in a,(CHDAT)
        or a
        ret

ch_wait_status:                 ; espera INT#, A=status
        push bc
        push de
        ld d,8                  ; ~8x65536 voltas de polling
cws_out:
        ld bc,0
cws_lp:
        in a,(CHCMD)
        bit 7,a
        jr z,cws_got
        dec bc
        ld a,b
        or c
        jr nz,cws_lp
        dec d
        jr nz,cws_out
        pop de
        pop bc
        ld a,$FF
        ld (last_err),a
        scf
        ret
cws_got:
        pop de
        pop bc
        ld a,$22                ; CMD_GET_STATUS
        out (CHCMD),a
        call ch_data_in
        ret c
        ld (last_err),a
        or a
        ret

ch_cmd_status:                  ; A=comando -> A=status
        out (CHCMD),a
        jp ch_wait_status

ch_discard:                     ; descarta bloco RD_USB_DATA0
        ld a,$27
        out (CHCMD),a
        call ch_data_in
        ret c
        or a
        ret z
        ld b,a
        ld hl,READBUF
        ld c,CHDAT
        inir
        or a
        ret

ch_cmd_expect:                  ; A=comando C=dado B=resposta
        out (CHCMD),a
        ld a,c
        out (CHDAT),a
        call ch_data_in
        ret c
        cp b
        ret z
        ld (last_err),a
        scf
        ret

; presenca + modo SD (sem mount): carry=chip ausente
ch_present:
        ld a,$06                ; CMD_CHECK_EXIST
        ld c,$57
        ld b,$A8
        call ch_cmd_expect
        ret c
        ld a,$15                ; CMD_SET_USB_MODE
        ld c,3                  ; host SD
        ld b,$51
        jp ch_cmd_expect

; mount (volta p/ a raiz): A=status, carry=timeout
ch_mount:
        ld b,5
cm_lp:
        push bc
        ld a,$31                ; CMD_DISK_MOUNT
        call ch_cmd_status
        pop bc
        ret c
        cp $14
        jr z,cm_ok
        ld (mount_err),a
        djnz cm_lp
        ld a,(mount_err)
        or a                    ; carry=0, A=erro do mount
        ret
cm_ok:
        call ch_discard         ; identificacao (36 B)
        ret c
        ld a,$14
        or a
        ret

ch_init:                        ; presenca+modo+mount
        call ch_present
        ret c
        jp ch_mount

ch_set_name:                    ; HL=nome ASCIIZ (<=14 c/ NUL)
        ld a,$2F                ; CMD_SET_FILE_NAME
        out (CHCMD),a
csn_lp:
        ld a,(hl)
        out (CHDAT),a
        inc hl
        or a
        jr nz,csn_lp
        ret

ch_open:                        ; HL=nome -> A=status
        push hl
        call ch_set_name
        pop hl
        ld a,$32                ; CMD_FILE_OPEN
        jp ch_cmd_status

ch_create:                      ; HL=nome -> A=status
        push hl
        call ch_set_name
        pop hl
        ld a,$34                ; CMD_FILE_CREATE
        jp ch_cmd_status

ch_dir_create:                  ; HL=nome -> A=status
        push hl
        call ch_set_name
        pop hl
        ld a,$40                ; CMD_DIR_CREATE
        jp ch_cmd_status

ch_erase_name:                  ; HL=nome -> A=status
        push hl
        call ch_set_name
        pop hl
        ld a,$35                ; CMD_FILE_ERASE (pelo nome)
        jp ch_cmd_status

ch_erase_open:                  ; apaga o aberto -> A=status
        ld a,$35
        jp ch_cmd_status

ch_close:                       ; A=1 atualiza tamanho, 0 nao
        push af
        ld a,$36                ; CMD_FILE_CLOSE
        out (CHCMD),a
        pop af
        out (CHDAT),a
        jp ch_wait_status

ch_query:                       ; DISK_QUERY -> querybuf (9 B)
        ld a,$3F
        call ch_cmd_status
        ret c
        cp $14
        jr nz,cq_err
        ld a,$27
        out (CHCMD),a
        call ch_data_in
        ret c
        cp 9
        jr nz,cq_err
        ld hl,querybuf
        ld b,9
        ld c,CHDAT
        inir
        or a
        ret
cq_err:
        scf
        ret

; le registro de enumeracao (32 B) p/ dirrec: carry=erro
ch_enum_record:
        ld a,$27
        out (CHCMD),a
        call ch_data_in
        ret c
        cp 32
        jr nz,cer_err
        ld hl,dirrec
        ld b,32
        ld c,CHDAT
        inir
        or a
        ret
cer_err:
        scf
        ret

ch_enum_first:                  ; enumeracao "*" no diretorio atual
        ld hl,str_star
        call ch_set_name
        ld a,$32
        jp ch_cmd_status

ch_enum_next:
        ld a,$33                ; CMD_FILE_ENUM_GO
        jp ch_cmd_status

; ---------- estado do cartao p/ o menu ----------
refresh_card:
        xor a
        ld (chip_ok),a
        ld (card_ok),a
        ld (mount_err),a
        call ch_present
        ret c
        ld a,1
        ld (chip_ok),a
        call ch_mount
        ret c
        cp $14
        jr nz,rc_fail
        call ch_query
        jr c,rc_fail
        ld hl,querybuf          ; setores totais
        ld de,total_sectors
        ld bc,4
        ldir
        ld hl,querybuf+4        ; setores livres
        ld de,free_sectors
        ld bc,4
        ldir
        ld a,(querybuf+8)       ; tipo FAT 1/2/3
        ld (fat_type),a
        ld hl,total_sectors
        call sectors_to_mb
        ld (total_mb),hl
        ld hl,free_sectors
        call sectors_to_mb
        ld (free_mb),hl
        ld a,1
        ld (card_ok),a
        ret
rc_fail:
        ld a,(last_err)
        ld (mount_err),a
        ret

sectors_to_mb:                  ; HL=ptr setores32 -> HL=MB (>>11)
        ld de,num32
        ld bc,4
        ldir
        ld b,11
stm_lp:
        ld hl,num32+3
        srl (hl)
        dec hl
        rr (hl)
        dec hl
        rr (hl)
        dec hl
        rr (hl)
        djnz stm_lp
        ld hl,(num32)
        ret

; ---------- navegacao por caminho (pathbuf "A/B/C", ""=raiz)
; mount + abre componente a componente. carry=erro.
navigate_path:
        call ch_mount
        ret c
        cp $14
        jr nz,np_err
        ld hl,pathbuf
        ld a,(hl)
        or a
        ret z                   ; raiz
np_comp:
        ld de,namebuf
np_copy:
        ld a,(hl)
        cp '/'
        jr z,np_open
        or a
        jr z,np_open
        ld (de),a
        inc de
        inc hl
        jr np_copy
np_open:
        push hl
        xor a
        ld (de),a
        ld hl,namebuf
        call ch_open
        pop hl
        ret c
        cp $41                  ; entrou no diretorio
        jr nz,np_err
        ld a,(hl)
        or a
        ret z
        inc hl                  ; pula '/'
        jr np_comp
np_err:
        scf
        ret

; converte dirrec 8.3 p/ nome com ponto em namebuf2
; carry=1 pular (./../apagado/LFN/volume)
rec_name:
        ld a,(dirrec)
        cp '.'
        jr z,rn_skip
        cp $E5
        jr z,rn_skip
        or a
        jr z,rn_skip
        ld a,(dirrec+11)
        cp $0F
        jr z,rn_skip
        and $08
        jr nz,rn_skip
        ld hl,dirrec
        ld de,namebuf2
        ld b,8
rn_base:
        ld a,(hl)
        cp ' '
        jr z,rn_ext
        ld (de),a
        inc de
        inc hl
        djnz rn_base
rn_ext:
        ld a,(dirrec+8)
        cp ' '
        jr z,rn_done
        ld a,'.'
        ld (de),a
        inc de
        ld hl,dirrec+8
        ld b,3
rn_ext_lp:
        ld a,(hl)
        cp ' '
        jr z,rn_done
        ld (de),a
        inc de
        inc hl
        djnz rn_ext_lp
rn_done:
        xor a
        ld (de),a
        or a
        ret
rn_skip:
        scf
        ret

; acrescenta namebuf2 ao pathbuf (com '/' se preciso)
; carry=1 caminho longo demais
path_append:
        ld hl,pathbuf
        ld b,0
pa_end:
        ld a,(hl)
        or a
        jr z,pa_at_end
        inc hl
        inc b
        jr pa_end
pa_at_end:
        ld a,b
        cp 220
        jr nc,pa_long
        or a
        jr z,pa_copy
        ld (hl),'/'
        inc hl
pa_copy:
        ld de,namebuf2
pa_lp:
        ld a,(de)
        ld (hl),a
        inc de
        inc hl
        or a
        jr nz,pa_lp
        or a
        ret
pa_long:
        scf
        ret

; trunca pathbuf no comprimento salvo em A
path_truncate:
        ld hl,pathbuf
        ld e,a
        ld d,0
        add hl,de
        xor a
        ld (hl),a
        ret

path_len:                       ; A=comprimento do pathbuf
        ld hl,pathbuf
        ld b,0
pl_lp:
        ld a,(hl)
        or a
        jr z,pl_done
        inc hl
        inc b
        jr pl_lp
pl_done:
        ld a,b
        ret

inc32:                          ; HL=ptr contador 32 bits ++
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret

inc_err:
        ld hl,(err_count)
        inc hl
        ld (err_count),hl
        ret

; ============================================================
; lotes por nivel de recursao (quadros em BATCHBUF)
; ============================================================
batch_frame:                    ; HL=BATCHBUF+depth*416
        ld hl,BATCHBUF
        ld a,(depth)
        or a
        ret z
        ld b,a
        ld de,BATCH_FRAME
bf_lp:
        add hl,de
        djnz bf_lp
        ret

batch_entry:                    ; A=indice -> HL=entrada
        push af
        call batch_frame
        pop af
        ld e,a                  ; DE=indice*13
        ld d,0
        push hl
        ld h,d
        ld l,e
        add hl,hl
        add hl,hl
        add hl,hl               ; *8
        ld b,h
        ld c,l
        srl b
        rr c                    ; *4
        add hl,bc               ; *12
        add hl,de               ; *13
        ex de,hl
        pop hl
        add hl,de
        ret

store_entry:                    ; A=indice; nome em namebuf2
        call batch_entry
        push hl
        ld b,13
        xor a
se_zero:
        ld (hl),a
        inc hl
        djnz se_zero
        pop hl
        ld de,namebuf2
        ld b,12
se_copy:
        ld a,(de)
        or a
        jr z,se_attr
        ld (hl),a
        inc hl
        inc de
        djnz se_copy
se_attr:
        call batch_entry_from_a
        ld de,12
        add hl,de
        ld a,(dirrec+11)
        ld (hl),a
        ret
batch_entry_from_a:             ; recomputa HL (A preservado? nao)
        ; indice guardado em store_idx pelo chamador
        ld a,(store_idx)
        jp batch_entry

load_entry:                     ; A=indice -> namebuf2/entry_attr
        call batch_entry
        ld de,namebuf2
        ld bc,12
        ldir
        xor a
        ld (de),a
        ld a,(hl)
        ld (entry_attr),a
        ret

level_var:                      ; HL=base do vetor -> HL=base+depth
        ld a,(depth)
        ld e,a
        ld d,0
        add hl,de
        ret

show_path:
        ld hl,pathbuf
        ld a,(hl)
        or a
        jr nz,sp_go
        ld hl,str_root
sp_go:
        jp show_current

cd_i_ptr:
        ld hl,cd_i_arr
        jp level_var
cd_batch_ptr:
        ld hl,cd_batch_arr
        jp level_var
dd_i_ptr:
        ld hl,dd_i_arr
        jp level_var
dd_batch_ptr:
        ld hl,dd_batch_arr
        jp level_var

; ============================================================
; contagem recursiva (opcao INFORMACOES)
; ============================================================
count_dir:
        ld hl,proc_arr
        call level_var
        xor a
        ld (hl),a
        ld hl,first_arr
        call level_var
        ld a,1
        ld (hl),a
cd_loop:
        call navigate_path
        jp c,cd_nav_err
        call show_path
        xor a
        ld (seen_sub),a
        ld hl,batch_count_arr
        call level_var
        xor a
        ld (hl),a
        call ch_enum_first
        jr c,cd_enum_err
cd_enum:
        cp $42
        jr z,cd_enum_done
        cp $1D
        jr nz,cd_enum_err
        call ch_enum_record
        jr c,cd_enum_err
        call rec_name
        jr c,cd_next
        ld a,(dirrec+11)
        and $10
        jr nz,cd_dir
        ld hl,first_arr
        call level_var
        ld a,(hl)
        or a
        jr z,cd_next
        ld hl,cnt_files
        call inc32
        jr cd_next
cd_dir:
        ld hl,first_arr
        call level_var
        ld a,(hl)
        or a
        jr z,cd_dir_seen
        ld hl,cnt_dirs
        call inc32
cd_dir_seen:
        ld hl,seen_sub
        inc (hl)
        ld a,(hl)
        ld b,a
        ld hl,proc_arr
        call level_var
        ld a,(hl)
        cp b
        jr nc,cd_next           ; ja processado em lote anterior
        ld hl,batch_count_arr
        call level_var
        ld a,(hl)
        cp BATCH_ENT
        jr nc,cd_next
        ld (store_idx),a
        push hl
        call store_entry
        pop hl
        inc (hl)
cd_next:
        call ch_enum_next
        jr c,cd_enum_err
        jr cd_enum
cd_enum_err:
        call inc_err
cd_enum_done:
        ld hl,first_arr
        call level_var
        xor a
        ld (hl),a
        ld hl,batch_count_arr
        call level_var
        ld a,(hl)
        or a
        ret z
        push af
        ld hl,cd_batch_arr
        call level_var
        pop af
        ld (hl),a
        ld hl,cd_i_arr
        call level_var
        xor a
        ld (hl),a
cd_sub_loop:
        call cd_i_ptr
        ld a,(hl)
        ld b,a
        call cd_batch_ptr
        ld a,(hl)
        cp b
        jp z,cd_loop
        jp c,cd_loop
        call cd_i_ptr
        ld a,(hl)
        call load_entry
        call path_len
        push af
        call path_append
        jr c,cd_sub_long
        ld a,(depth)
        cp MAX_DEPTH-1
        jr nc,cd_sub_deep
        inc a
        ld (depth),a
        call count_dir
        ld a,(depth)
        dec a
        ld (depth),a
        jr cd_sub_done
cd_sub_long:
        call inc_err
        jr cd_sub_done
cd_sub_deep:
        call inc_err
cd_sub_done:
        pop af
        call path_truncate
        ld hl,proc_arr
        call level_var
        inc (hl)
        call cd_i_ptr
        inc (hl)
        call poll_cancel
        ld a,(cancelled)
        or a
        ret nz
        jr cd_sub_loop
cd_nav_err:
        call inc_err
        scf
        ret

; ============================================================
; apagar recursivo (formatacao rapida/completa)
; carry=erro fatal; cancelled=1 se usuario cancelou
; ============================================================
delete_dir:
dd_loop:
        ; foto do total apagado (deteccao de lote sem progresso)
        ld hl,(del_files)
        ld de,(del_dirs)
        add hl,de
        push hl
        ld hl,dd_snap_arr
        ld a,(depth)
        add a,a
        ld e,a
        ld d,0
        add hl,de
        pop de
        ld (hl),e
        inc hl
        ld (hl),d
        call navigate_path
        jr c,dd_nav_err
        ld a,1
        ld (cwd_valid),a
        call show_path
        ld hl,batch_count_arr
        call level_var
        xor a
        ld (hl),a
        call ch_enum_first
        jr c,dd_enum_err
dd_enum:
        cp $42
        jr z,dd_enum_done
        cp $1D
        jr nz,dd_enum_err
        call ch_enum_record
        jr c,dd_enum_err
        call rec_name
        jr c,dd_next
        ld hl,batch_count_arr
        call level_var
        ld a,(hl)
        cp BATCH_ENT
        jr nc,dd_enum_done      ; lote cheio: processa e reenumera
        ld (store_idx),a
        push hl
        call store_entry
        pop hl
        inc (hl)
dd_next:
        call ch_enum_next
        jr c,dd_enum_err
        jr dd_enum
dd_enum_err:
        call inc_err
        scf
        ret
dd_nav_err:
        call inc_err
        scf
        ret
dd_enum_done:
        ld hl,batch_count_arr
        call level_var
        ld a,(hl)
        or a
        ret z                   ; diretorio vazio: sucesso
        push af
        ld hl,dd_batch_arr
        call level_var
        pop af
        ld (hl),a
        ld hl,dd_i_arr
        call level_var
        xor a
        ld (hl),a
dd_item_loop:
        call dd_i_ptr
        ld a,(hl)
        ld b,a
        call dd_batch_ptr
        ld a,(hl)
        cp b
        jr z,dd_batch_done
        jr c,dd_batch_done
        call poll_cancel
        ld a,(cancelled)
        or a
        ret nz
        call dd_i_ptr
        ld a,(hl)
        call load_entry
        ld hl,namebuf2
        call show_current
        ld a,(entry_attr)
        and $10
        jr nz,dd_dir_item
        call dd_delete_file
        jr dd_item_next
dd_dir_item:
        call dd_delete_dir_item
        ld a,(cancelled)
        or a
        ret nz
dd_item_next:
        call update_counters
        ld a,(del_files)
        and $1F
        cp 29
        jr c,dd_bar
        ld a,28
dd_bar:
        call draw_bar
        call dd_i_ptr
        inc (hl)
        jr dd_item_loop
dd_batch_done:
        ld hl,(del_files)
        ld de,(del_dirs)
        add hl,de
        push hl
        ld hl,dd_snap_arr
        ld a,(depth)
        add a,a
        ld e,a
        ld d,0
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        pop hl
        or a
        sbc hl,de
        jr z,dd_no_progress
        jp dd_loop
dd_no_progress:
        call inc_err
        ld a,$43
        ld (last_err),a
        scf
        ret

; apaga arquivo namebuf2 no diretorio pathbuf
dd_delete_file:
        ld a,(cwd_valid)
        or a
        jr nz,ddf_erase
        call navigate_path
        jr c,ddf_err
        ld a,1
        ld (cwd_valid),a
ddf_erase:
        ld hl,namebuf2
        call ch_erase_name
        jr c,ddf_fallback
        cp $14
        jr z,ddf_ok
ddf_fallback:
        ; tenta limpar atributo (somente leitura etc.) e repetir
        call navigate_path
        jr c,ddf_err
        ld a,1
        ld (cwd_valid),a
        ld hl,namebuf2
        call ch_open
        jr c,ddf_err
        cp $14
        jr nz,ddf_err
        call clear_attr_open
        xor a
        call ch_close
        ld hl,namebuf2
        call ch_erase_name
        jr c,ddf_err
        cp $14
        jr nz,ddf_err
ddf_ok:
        ld hl,del_files
        jp inc32
ddf_err:
        jp inc_err

; apaga subdiretorio namebuf2 (conteudo + ele mesmo)
dd_delete_dir_item:
        call path_len
        push af
        call path_append
        jr c,dddi_long
        ld a,(depth)
        cp MAX_DEPTH-1
        jr nc,dddi_deep
        inc a
        ld (depth),a
        call delete_dir
        push af
        ld a,(depth)
        dec a
        ld (depth),a
        pop af
        jr c,dddi_sub_err
        ld a,(cancelled)
        or a
        jr nz,dddi_out
        pop af
        push af
        call path_truncate
        ; reabre a pasta (vazia) a partir do pai e apaga
        call dd_i_ptr
        ld a,(hl)
        call load_entry
        call navigate_path
        jr c,dddi_err
        ld hl,namebuf2
        call ch_open
        jr c,dddi_err
        cp $41
        jr nz,dddi_err
        call ch_erase_open
        jr c,dddi_err
        cp $14
        jr nz,dddi_err
        ld hl,del_dirs
        call inc32
        xor a
        ld (cwd_valid),a
        jr dddi_out
dddi_long:
        call inc_err
        jr dddi_out
dddi_deep:
        call inc_err
        jr dddi_out
dddi_sub_err:
        ; erro dentro da subpasta ja contado; nao apaga a pasta
        xor a
        ld (cwd_valid),a
        jr dddi_out
dddi_err:
        call inc_err
        xor a
        ld (cwd_valid),a
dddi_out:
        pop af
        jp path_truncate

; limpa somente-leitura/oculto/sistema do arquivo aberto
clear_attr_open:
        ld a,$37                ; CMD_DIR_INFO_READ
        out (CHCMD),a
        ld a,$FF
        out (CHDAT),a
        call ch_wait_status
        ret c
        cp $14
        jr nz,cao_err
        call ch_enum_record     ; registro -> dirrec
        ret c
        ld a,(dirrec+11)
        and $F8
        ld b,a
        ld a,$2E                ; CMD_WR_OFS_DATA
        out (CHCMD),a
        ld a,11
        out (CHDAT),a
        ld a,1
        out (CHDAT),a
        ld a,b
        out (CHDAT),a
        ld a,$38                ; CMD_DIR_INFO_SAVE
        jp ch_cmd_status
cao_err:
        scf
        ret

; ============================================================
; aritmetica 32 bits (ponteiros LE)
; ============================================================
copy32:                         ; HL=origem DE=destino
        ld bc,4
        ldir
        ret

add32:                          ; (HL)+=(DE)
        or a
        ld b,4
a32_lp:
        ld a,(de)
        adc a,(hl)
        ld (hl),a
        inc hl
        inc de
        djnz a32_lp
        ret

sub32:                          ; (HL)-=(DE)
        or a
        ld b,4
s32_lp:
        ld a,(de)
        ld c,a
        ld a,(hl)
        sbc a,c
        ld (hl),a
        inc hl
        inc de
        djnz s32_lp
        ret

cmp32:                          ; carry se (HL)<(DE), zero se igual
        inc hl
        inc hl
        inc hl
        inc de
        inc de
        inc de
        ld b,4
c32_lp:
        ld a,(de)
        ld c,a
        ld a,(hl)
        cp c
        jr nz,c32_done
        dec hl
        dec de
        djnz c32_lp
        xor a                   ; iguais: zero, sem carry
        ret
c32_done:
        ret                     ; carry/zero do CP

is_zero32:                      ; HL=ptr, zero se valor=0
        ld a,(hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        ret

; ============================================================
; transferencia em blocos (BYTE_WRITE/BYTE_READ)
; ============================================================
; escreve BC bytes: de xfer_src, ou zeros se xfer_zero=1
; carry=erro; xfer_actual=bytes aceitos pelo chip
write_chunk:
        ld (xfer_len),bc
        xor a
        ld (xfer_actual),a
        ld (xfer_actual+1),a
        ld a,$3C                ; CMD_BYTE_WRITE
        out (CHCMD),a
        ld a,c
        out (CHDAT),a
        ld a,b
        out (CHDAT),a
wc_wait:
        call ch_wait_status
        ret c
        cp $1E
        jr z,wc_block
        cp $14
        jr z,wc_done
        scf
        ret
wc_block:
        ld a,$2D                ; CMD_WR_REQ_DATA
        out (CHCMD),a
        call ch_data_in
        ret c
        or a
        jr z,wc_go
        ld b,a
        push bc
        ld a,(xfer_zero)
        or a
        jr nz,wc_zero_src
        ld hl,(xfer_src)
        jr wc_otir
wc_zero_src:
        ld hl,ZEROBUF
wc_otir:
        ld c,CHDAT
        otir
        ld a,(xfer_zero)
        or a
        jr nz,wc_count
        ld (xfer_src),hl
wc_count:
        pop bc
        ld a,b
        ld hl,(xfer_actual)
        ld e,a
        ld d,0
        add hl,de
        ld (xfer_actual),hl
wc_go:
        ld a,$3D                ; CMD_BYTE_WR_GO
        out (CHCMD),a
        jr wc_wait
wc_done:
        ld hl,(xfer_actual)
        ld de,(xfer_len)
        or a
        sbc hl,de
        ret z
        scf                     ; aceitou menos que o pedido
        ret

; le BC bytes conferindo zeros; carry=erro/divergencia
read_verify_chunk:
        ld (xfer_len),bc
        xor a
        ld (xfer_actual),a
        ld (xfer_actual+1),a
        ld a,$3A                ; CMD_BYTE_READ
        out (CHCMD),a
        ld a,c
        out (CHDAT),a
        ld a,b
        out (CHDAT),a
rvc_wait:
        call ch_wait_status
        ret c
        cp $1D
        jr z,rvc_block
        cp $14
        jr z,rvc_done
        scf
        ret
rvc_block:
        ld a,$27                ; CMD_RD_USB_DATA0
        out (CHCMD),a
        call ch_data_in
        ret c
        or a
        jr z,rvc_go
        ld b,a
        push bc
        ld hl,READBUF
        ld c,CHDAT
        inir
        pop bc
        ld a,b
        ld hl,(xfer_actual)
        ld e,a
        ld d,0
        add hl,de
        ld (xfer_actual),hl
        ld hl,READBUF
rvc_check:
        ld a,(hl)
        or a
        jr nz,rvc_bad
        inc hl
        djnz rvc_check
rvc_go:
        ld a,$3B                ; CMD_BYTE_RD_GO
        out (CHCMD),a
        jr rvc_wait
rvc_bad:
        ld a,$FE
        ld (last_err),a
        scf
        ret
rvc_done:
        ld hl,(xfer_actual)
        ld de,(xfer_len)
        or a
        sbc hl,de
        ret z
        scf
        ret

get_file_size32:                ; -> file_size32, carry=timeout
        ld a,$0C                ; CMD_GET_FILE_SIZE
        out (CHCMD),a
        ld a,$68
        out (CHDAT),a
        ld hl,file_size32
        ld b,4
gfs_lp:
        push bc
        push hl
        call ch_data_in
        pop hl
        pop bc
        ret c
        ld (hl),a
        inc hl
        djnz gfs_lp
        or a
        ret

make_temp_name:                 ; A=indice 1..99 -> tempname
        ld b,a
        ld hl,tempname
        ld (hl),'Z'
        inc hl
        ld (hl),'0'
        inc hl
        ld (hl),'0'
        inc hl
        ld (hl),'0'
        inc hl
        ld (hl),'0'
        inc hl
        ld (hl),'0'
        inc hl
        ld a,b
        ld c,0
mtn_tens:
        cp 10
        jr c,mtn_units
        sub 10
        inc c
        jr mtn_tens
mtn_units:
        push af
        ld a,c
        add a,'0'
        ld (hl),a
        inc hl
        pop af
        add a,'0'
        ld (hl),a
        inc hl
        ld (hl),'.'
        inc hl
        ld (hl),'T'
        inc hl
        ld (hl),'M'
        inc hl
        ld (hl),'P'
        inc hl
        xor a
        ld (hl),a
        ret

; progresso da fase de zeros/verificacao
zf_progress:
        ; escala: MB se total>=16MiB, senao KB
        ld hl,zf_total
        ld de,const_16mb
        call cmp32
        jr c,zfp_kb
        ld b,20
        jr zfp_shift
zfp_kb:
        ld b,10
zfp_shift:
        push bc
        ld hl,zf_total
        ld de,zf_total_scaled
        call copy32
        pop bc
        push bc
        ld hl,zf_total_scaled
        call shift_right32
        ld hl,zf_written
        ld de,num32
        call copy32
        pop bc
        ld hl,num32
        call shift_right32
        ; num32 *= 100
        ld hl,num32
        ld de,zf_tmp32
        call copy32
        ld b,99
zfp_mul:
        push bc
        ld hl,num32
        ld de,zf_tmp32
        call add32
        pop bc
        djnz zfp_mul
        ld hl,(zf_total_scaled)
        ld a,h
        or l
        jr z,zfp_100
        ld (div_divisor),hl
        call div32_16           ; num32=percentual
        ld a,(num32)
        cp 101
        jr c,zfp_pct
zfp_100:
        ld a,100
zfp_pct:
        ld b,a
        ld a,(zf_last_pct)
        cp b
        ret z
        ld a,b
        ld (zf_last_pct),a
        push bc
        call draw_percent
        pop bc
        ld a,b                  ; celulas = pct*28/100
        ld l,a
        ld h,0
        ld de,28
        push hl
        pop bc
        ld hl,0
zfp_cells_mul:
        ld a,b
        or c
        jr z,zfp_cells_div
        add hl,de
        dec bc
        jr zfp_cells_mul
zfp_cells_div:
        ld de,100
        call div16
        ld a,l
        jp draw_bar

shift_right32:                  ; HL=ptr B=bits
        ld a,b
        or a
        ret z
sr32_lp:
        push bc
        push hl
        inc hl
        inc hl
        inc hl
        srl (hl)
        dec hl
        rr (hl)
        dec hl
        rr (hl)
        dec hl
        rr (hl)
        pop hl
        pop bc
        djnz sr32_lp
        ret

; ============================================================
; zerar espaco livre (+ verificacao opcional)
; carry=erro; cancelled=1 se cancelado (temporarios apagados)
; ============================================================
zero_fill:
        ld hl,str_phase_zero
        call set_phase
        xor a
        ld (zf_open),a
        ld (zf_files),a
        ld (zf_short),a
        ld a,$FF
        ld (zf_last_pct),a
        call ch_init
        jp c,zf_fail0
        cp $14
        jp nz,zf_fail0
        call ch_query
        jp c,zf_fail0
        ld hl,querybuf+4        ; setores livres -> bytes (<<9)
        ld de,zf_total
        call copy32
        ld b,9
zf_shl:
        push bc
        ld hl,zf_total
        sla (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        pop bc
        djnz zf_shl
        ld hl,zf_total
        call is_zero32
        ret z                   ; nada livre: sucesso
        ld hl,0
        ld (zf_written),hl
        ld (zf_written+2),hl
        ld a,1
        ld (zf_idx),a
zf_file_loop:
        ld hl,zf_total
        ld de,zf_remain
        call copy32
        ld hl,zf_remain
        ld de,zf_written
        call sub32
        ld hl,zf_remain
        call is_zero32
        jp z,zf_write_done
        ld hl,zf_remain         ; alvo=min(512MiB, restante)
        ld de,const_512mb
        call cmp32
        jr c,zf_target_remain
        ld hl,const_512mb
        ld de,zf_target
        call copy32
        jr zf_create
zf_target_remain:
        ld hl,zf_remain
        ld de,zf_target
        call copy32
zf_create:
        ld a,(zf_idx)
        cp 100
        jp nc,zf_fail
        call make_temp_name
        ld hl,tempname
        call show_current
        call ch_mount
        jp c,zf_fail
        cp $14
        jp nz,zf_fail
        ld hl,tempname
        call ch_create
        jp c,zf_fail
        cp $14
        jp nz,zf_fail
        ld a,1
        ld (zf_open),a
        ld a,(zf_idx)
        ld (zf_files),a
        ld hl,zf_target
        ld de,zf_file_remain
        call copy32
zf_chunk_loop:
        ld hl,zf_file_remain
        call is_zero32
        jr z,zf_file_done
        call zf_chunk_size      ; BC=chunk, grava zf_chunk32
        ld a,1
        ld (xfer_zero),a
        call write_chunk
        jr c,zf_write_err
        ld hl,zf_written
        ld de,zf_chunk32
        call add32
        ld hl,zf_file_remain
        ld de,zf_chunk32
        call sub32
        call zf_progress
        call poll_cancel
        ld a,(cancelled)
        or a
        jr nz,zf_cancel_cleanup
        jr zf_chunk_loop
zf_file_done:
        ld a,1
        call ch_close
        xor a
        ld (zf_open),a
        ld hl,zf_idx
        inc (hl)
        jp zf_file_loop
zf_write_err:
        ; fim do espaco a menos de 2MiB do alvo: aceita
        ld hl,zf_total
        ld de,zf_remain
        call copy32
        ld hl,zf_remain
        ld de,zf_written
        call sub32
        ld hl,zf_remain
        ld de,const_2mb
        call cmp32
        jp nc,zf_fail
        ld a,1
        ld (zf_short),a
        ld a,1
        call ch_close
        xor a
        ld (zf_open),a
zf_write_done:
        ld a,(opt_verify)
        or a
        jr z,zf_delete_temps
        call zf_verify
        jp c,zf_fail
        ld a,(cancelled)
        or a
        jr nz,zf_cancel_cleanup
zf_delete_temps:
        ld hl,str_phase_cleanup
        call set_phase
        call zf_delete_all_temps
        ld a,28
        call draw_bar
        ld a,100
        call draw_percent
        or a
        ret
zf_cancel_cleanup:
        call zf_cleanup
        or a                    ; cancelado nao e erro fatal
        ret
zf_fail:
        call zf_cleanup
zf_fail0:
        scf
        ret

zf_chunk_size:                  ; BC=min(65535, zf_file_remain)
        ld hl,zf_file_remain
        ld de,const_65535
        call cmp32
        jr c,zcs_small
        ld bc,65535
        jr zcs_store
zcs_small:
        ld bc,(zf_file_remain)
zcs_store:
        ld (zf_chunk32),bc
        xor a
        ld (zf_chunk32+2),a
        ld (zf_chunk32+3),a
        ret

zf_cleanup:                     ; fecha e apaga temporarios
        ld a,(zf_open)
        or a
        jr z,zfc_delete
        ld a,1
        call ch_close
        xor a
        ld (zf_open),a
zfc_delete:
        jp zf_delete_all_temps

zf_delete_all_temps:
        ld a,(zf_files)
        or a
        ret z
        call ch_mount
        ret c
        ld a,1
        ld (zf_idx),a
zfdt_loop:
        ld a,(zf_idx)
        ld b,a
        ld a,(zf_files)
        cp b
        ret c
        ld a,b
        call make_temp_name
        ld hl,tempname
        call show_current
        ld hl,tempname
        call ch_erase_name
        jr c,zfdt_next
        cp $14
        jr z,zfdt_next
        call inc_err
zfdt_next:
        ld hl,zf_idx
        inc (hl)
        jr zfdt_loop

zf_verify:
        ld hl,str_phase_verify
        call set_phase
        ld a,$FF
        ld (zf_last_pct),a
        ld hl,0
        ld (zf_written),hl
        ld (zf_written+2),hl
        ld a,1
        ld (zf_idx),a
zfv_file_loop:
        ld a,(zf_idx)
        ld b,a
        ld a,(zf_files)
        cp b
        ret c
        ld a,b
        call make_temp_name
        ld hl,tempname
        call show_current
        call ch_mount
        ret c
        cp $14
        jr nz,zfv_err
        ld hl,tempname
        call ch_open
        ret c
        cp $14
        jr nz,zfv_err
        ld a,1
        ld (zf_open),a
        call get_file_size32
        ret c
        ld hl,file_size32
        ld de,zf_file_remain
        call copy32
zfv_chunk_loop:
        ld hl,zf_file_remain
        call is_zero32
        jr z,zfv_file_done
        call zf_chunk_size
        call read_verify_chunk
        jr c,zfv_err
        ld hl,zf_written
        ld de,zf_chunk32
        call add32
        ld hl,zf_file_remain
        ld de,zf_chunk32
        call sub32
        call zf_progress
        call poll_cancel
        ld a,(cancelled)
        or a
        jr nz,zfv_cancel
        jr zfv_chunk_loop
zfv_file_done:
        xor a
        call ch_close
        xor a
        ld (zf_open),a
        ld hl,zf_idx
        inc (hl)
        jr zfv_file_loop
zfv_cancel:
        xor a
        call ch_close
        xor a
        ld (zf_open),a
        or a
        ret
zfv_err:
        scf
        ret

; ============================================================
; estrutura PL48: pastas BASIC/JOGOS/DADOS + LEIAME.TXT
; ============================================================
make_structure:
        ld hl,struct_dirs
        ld (ms_ptr),hl
        ld a,3
        ld (ms_count),a
ms_dir_loop:
        ld hl,(ms_ptr)
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld (ms_ptr),hl
        ex de,hl
        ld (ms_name),hl
        call show_current
        call ch_mount
        ret c
        cp $14
        jp nz,ms_err
        ld hl,(ms_name)
        call ch_open
        jp c,ms_err
        cp $41
        jr z,ms_dir_next        ; ja existe
        cp $14
        jr z,ms_dir_file        ; existe arquivo com o nome
        cp $42
        jr nz,ms_dir_err
        ld hl,(ms_name)
        call ch_dir_create
        jr c,ms_dir_err
        cp $41
        jr z,ms_dir_created
        cp $14
        jr nz,ms_dir_err
ms_dir_created:
        xor a
        call ch_close
        jr ms_dir_next
ms_dir_file:
        call inc_err
        jr ms_dir_next
ms_dir_err:
        call inc_err
ms_dir_next:
        ld hl,ms_count
        dec (hl)
        jr nz,ms_dir_loop
        ; LEIAME.TXT (mantem se ja existir)
        ld hl,str_leiame_name
        call show_current
        call ch_mount
        ret c
        cp $14
        jp nz,ms_err
        ld hl,str_leiame_name
        call ch_open
        jp c,ms_err
        cp $14
        jr z,ms_leiame_exists
        cp $42
        jr nz,ms_leiame_err
        ld hl,str_leiame_name
        call ch_create
        jr c,ms_leiame_err
        cp $14
        jr nz,ms_leiame_err
        xor a
        ld (xfer_zero),a
        ld hl,leiame_text
        ld (xfer_src),hl
        ld bc,leiame_len
        call write_chunk
        jr c,ms_leiame_err
        ld a,1
        call ch_close
        or a
        ret
ms_leiame_exists:
        xor a
        call ch_close
        or a
        ret
ms_leiame_err:
        call inc_err
        or a
        ret
ms_err:
        scf
        ret

; ============================================================
; textos
; ============================================================
str_title:      defb "FORMAT SD - MC 1000B",0
str_subtitle:   defb "PL48 + CH376S - MODO CG6",0
str_sep:        defb "--------------------------------",0
str_no_chip:    defb "CH376S NAO DETECTADO NA PL48",0
str_no_card:    defb "CARTAO NAO MONTADO - ERRO $",0
str_fat:        defb "FAT",0
str_mb_free:    defb "MB LIVRE ",0
str_mb:         defb "MB",0
str_warn:       defb "ATENCAO: APAGA DADOS DE VERDADE",0
str_limit1:     defb "CH376S NAO CRIA FAT NOVA:",0
str_limit2:     defb "CARTAO VIRGEM/EXFAT: PC PRIMEIRO",0
str_footer:     defb "1-7 ESCOLHE ESPACO MOVE ENTER OK",0
str_key_menu:   defb "TECLA VOLTA AO MENU",0
str_star:       defb "*",0
str_root:       defb "/",0
str_sim:        defb "SIM",0
str_prompt:     defb "> ",0

menu_items:
        defw mi1,mi2,mi3,mi4,mi5,mi6,mi7
mi1:    defb "1 INFORMACOES DO CARTAO",0
mi2:    defb "2 RAPIDA - APAGA TUDO",0
mi3:    defb "3 COMPLETA - APAGA E ZERA",0
mi4:    defb "4 COMPLETA + VERIFICACAO",0
mi5:    defb "5 RAPIDA + ESTRUTURA PL48",0
mi6:    defb "6 SO ESTRUTURA PL48",0
mi7:    defb "7 SAIR PARA O BASIC",0

desc_lines:
        defw d10,d11,d12,d13
        defw d20,d21,d22,d23
        defw d30,d31,d32,d33
        defw d40,d41,d42,d43
        defw d50,d51,d52,d53
        defw d60,d61,d62,d63
        defw d70,d71,d72,d73
d10:    defb "MOSTRA TIPO FAT, TAMANHO,",0
d11:    defb "ESPACO LIVRE E QUANTIDADE",0
d12:    defb "DE ARQUIVOS E PASTAS.",0
d13:    defb "NAO APAGA NADA.",0
d20:    defb "APAGA TODOS OS ARQUIVOS E",0
d21:    defb "PASTAS DO CARTAO, INCLUSIVE",0
d22:    defb "SUBPASTAS. MANTEM O TIPO",0
d23:    defb "FAT E O ROTULO DO VOLUME.",0
d30:    defb "APAGA TUDO E DEPOIS GRAVA",0
d31:    defb "ZEROS EM TODO O ESPACO LIVRE,",0
d32:    defb "APAGANDO O TEMPORARIO NO FIM.",0
d33:    defb "LENTA: VEJA O TEMPO ESTIMADO.",0
d40:    defb "COMO A COMPLETA, MAS LE DE",0
d41:    defb "VOLTA E CONFERE CADA BYTE",0
d42:    defb "GRAVADO ANTES DE APAGAR O",0
d43:    defb "TEMPORARIO. A MAIS LENTA.",0
d50:    defb "APAGA TUDO E CRIA AS PASTAS",0
d51:    defb "BASIC, JOGOS E DADOS, COM O",0
d52:    defb "ARQUIVO LEIAME.TXT NA RAIZ.",0
d53:    defb "CARTAO PRONTO P/ USO NA PL48.",0
d60:    defb "NAO APAGA NADA. SO CRIA AS",0
d61:    defb "PASTAS BASIC, JOGOS E DADOS",0
d62:    defb "E O LEIAME.TXT, SE FALTAREM.",0
d63:    defb "CONTEUDO EXISTENTE FICA.",0
d70:    defb "RESET FRIO PARA O BASIC DA",0
d71:    defb "ROM B. NADA E APAGADO.",0
d72:    defb "USE EXIT NO BASIC P/ FECHAR",0
d73:    defb "ARQUIVOS ANTES DE RETIRAR.",0

str_nc1:        defb "CARTAO NAO MONTADO",0
str_nc2:        defb "CONFIRA SE O CARTAO ESTA NO",0
str_nc3:        defb "SOQUETE DA PL48 E SE ESTA EM",0
str_nc4:        defb "FAT12, FAT16 OU FAT32, ATE",0
str_nc5:        defb "32GB. EXFAT NAO E ACEITO.",0
str_nc6:        defb "CARTAO VIRGEM OU CORROMPIDO:",0
str_nc7:        defb "FORMATE EM FAT NO PC PRIMEIRO.",0

str_cs_warn:    defb "APAGA TODOS OS DADOS",0
str_cs1:        defb "ARQUIVOS E PASTAS DO CARTAO",0
str_cs2:        defb "SERAO APAGADOS SEM VOLTA.",0
str_cs_zero:    defb "DEPOIS ZERA O ESPACO LIVRE.",0
str_est:        defb "TEMPO ESTIMADO: ",0
str_est_min:    defb " MIN",0
str_est_h:      defb " H (APROX.)",0
str_cs_self1:   defb "SE CARREGOU DO PROPRIO CARTAO,",0
str_cs_self2:   defb "O FORMATSD.BIN TAMBEM APAGA.",0
str_cs_type:    defb "DIGITE SIM E ENTER P/ FORMATAR:",0
str_cs_cancel:  defb "ENTER SEM SIM CANCELA.",0
str_cs_struct1: defb "NAO APAGA NADA. CRIA PASTAS E",0
str_cs_struct2: defb "LEIAME.TXT SE FALTAREM.",0
str_cs_sn:      defb "S CONFIRMA - N CANCELA",0

str_info_title: defb "INFORMACOES DO CARTAO",0
str_info_fat:   defb "TIPO FAT: FAT",0
str_info_total: defb "TAMANHO: ",0
str_info_free:  defb "LIVRE: ",0
str_info_used:  defb "USADO: ",0
str_info_counting: defb "CONTANDO ARQUIVOS E PASTAS...",0
str_info_files: defb "ARQUIVOS: ",0
str_info_dirs:  defb "PASTAS: ",0
str_info_note1: defb "NOMES SAO 8.3. NOME LONGO DO",0
str_info_note2: defb "PC APARECE PELO APELIDO CURTO.",0
str_errors:     defb "ERROS: ",0

str_current:    defb "ATUAL:",0
str_cancel_hint: defb "C CANCELA ENTRE AS ETAPAS",0
str_deleted:    defb "APAGADOS: ",0
str_del_files:  defb " ARQ ",0
str_del_dirs:   defb " PASTAS",0
str_phase_del:  defb "APAGANDO ARQUIVOS E PASTAS...",0
str_phase_zero: defb "GRAVANDO ZEROS NO ESPACO LIVRE",0
str_phase_verify: defb "VERIFICANDO OS ZEROS GRAVADOS",0
str_phase_struct: defb "CRIANDO A ESTRUTURA PL48...",0
str_phase_cleanup: defb "APAGANDO ARQUIVOS TEMPORARIOS",0

str_done:       defb "CONCLUIDO",0
str_done_struct: defb "ESTRUTURA PL48 PRONTA NO CARTAO.",0
str_done_note:  defb "TECLA VOLTA AO MENU. R RELER.",0
str_cancelled:  defb "CANCELADO",0
str_cancelled_note: defb "O QUE JA FOI APAGADO NAO VOLTA.",0
str_error:      defb "ERRO NA OPERACAO",0
str_error_code: defb "CODIGO DO CH376S: $",0
str_error_note1: defb "CONFIRA O CARTAO, TECLE R NO",0
str_error_note2: defb "MENU E TENTE DE NOVO.",0

struct_dirs:
        defw str_dir_basic,str_dir_jogos,str_dir_dados
str_dir_basic:  defb "BASIC",0
str_dir_jogos:  defb "JOGOS",0
str_dir_dados:  defb "DADOS",0
str_leiame_name: defb "LEIAME.TXT",0

leiame_text:
        defb "CARTAO SD DA PL48 - MC 1000B",13,10
        defb "=============================",13,10,13,10
        defb "Pastas deste cartao:",13,10
        defb "  BASIC  programas BASIC (.BAS)",13,10
        defb "  JOGOS  jogos p/ TLOAD (.BIN)",13,10
        defb "  DADOS  arquivos de dados",13,10,13,10
        defb "Nomes no formato 8.3, maiusculas.",13,10
        defb "Exemplo: TLOAD ",34,"JOGO.BIN",34,13,10,13,10
        defb "Preparado por Marcelo Coelho Silva",13,10
leiame_end:
leiame_len equ leiame_end-leiame_text

const_512mb:    defb $00,$00,$00,$20
const_2mb:      defb $00,$00,$20,$00
const_16mb:     defb $00,$00,$00,$01
const_65535:    defb $FF,$FF,$00,$00

; ============================================================
; fonte 3x5 (bits 2,1,0 de cada byte = pixels da linha)
; ============================================================
charset:
        defb " ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        defb "0123456789.,:;!?/-+()[]%*=<>#'"
        defb 92,124,95,34,0
font:
        defb %000,%000,%000,%000,%000  ; ' '
        defb %010,%101,%111,%101,%101  ; 'A'
        defb %110,%101,%110,%101,%110  ; 'B'
        defb %011,%100,%100,%100,%011  ; 'C'
        defb %110,%101,%101,%101,%110  ; 'D'
        defb %111,%100,%110,%100,%111  ; 'E'
        defb %111,%100,%110,%100,%100  ; 'F'
        defb %011,%100,%101,%101,%011  ; 'G'
        defb %101,%101,%111,%101,%101  ; 'H'
        defb %111,%010,%010,%010,%111  ; 'I'
        defb %001,%001,%001,%101,%010  ; 'J'
        defb %101,%110,%100,%110,%101  ; 'K'
        defb %100,%100,%100,%100,%111  ; 'L'
        defb %101,%111,%101,%101,%101  ; 'M'
        defb %101,%111,%111,%101,%101  ; 'N'
        defb %010,%101,%101,%101,%010  ; 'O'
        defb %110,%101,%110,%100,%100  ; 'P'
        defb %010,%101,%101,%110,%011  ; 'Q'
        defb %110,%101,%110,%101,%101  ; 'R'
        defb %011,%100,%010,%001,%110  ; 'S'
        defb %111,%010,%010,%010,%010  ; 'T'
        defb %101,%101,%101,%101,%111  ; 'U'
        defb %101,%101,%101,%101,%010  ; 'V'
        defb %101,%101,%101,%111,%101  ; 'W'
        defb %101,%101,%010,%101,%101  ; 'X'
        defb %101,%101,%010,%010,%010  ; 'Y'
        defb %111,%001,%010,%100,%111  ; 'Z'
        defb %111,%101,%101,%101,%111  ; '0'
        defb %010,%110,%010,%010,%111  ; '1'
        defb %110,%001,%010,%100,%111  ; '2'
        defb %110,%001,%010,%001,%110  ; '3'
        defb %101,%101,%111,%001,%001  ; '4'
        defb %111,%100,%110,%001,%110  ; '5'
        defb %011,%100,%110,%101,%010  ; '6'
        defb %111,%001,%010,%010,%010  ; '7'
        defb %010,%101,%010,%101,%010  ; '8'
        defb %010,%101,%011,%001,%110  ; '9'
        defb %000,%000,%000,%000,%010  ; '.'
        defb %000,%000,%000,%010,%100  ; ','
        defb %000,%010,%000,%010,%000  ; ':'
        defb %000,%010,%000,%010,%100  ; ';'
        defb %010,%010,%010,%000,%010  ; '!'
        defb %110,%001,%010,%000,%010  ; '?'
        defb %001,%001,%010,%100,%100  ; '/'
        defb %000,%000,%111,%000,%000  ; '-'
        defb %000,%010,%111,%010,%000  ; '+'
        defb %001,%010,%010,%010,%001  ; '('
        defb %100,%010,%010,%010,%100  ; ')'
        defb %011,%010,%010,%010,%011  ; '['
        defb %110,%010,%010,%010,%110  ; ']'
        defb %101,%001,%010,%100,%101  ; '%'
        defb %000,%101,%010,%101,%000  ; '*'
        defb %000,%111,%000,%111,%000  ; '='
        defb %001,%010,%100,%010,%001  ; '<'
        defb %100,%010,%001,%010,%100  ; '>'
        defb %101,%111,%101,%111,%101  ; '#'
        defb %010,%010,%100,%000,%000  ; "'"
        defb %100,%100,%010,%001,%001  ; '\\'
        defb %010,%010,%010,%010,%010  ; '|'
        defb %000,%000,%000,%000,%111  ; '_'
        defb %101,%101,%000,%000,%000  ; '"'

; ============================================================
; variaveis
; ============================================================
sel:            defb 0
chip_ok:        defb 0
card_ok:        defb 0
mount_err:      defb 0
last_err:       defb 0
fat_type:       defb 0
total_mb:       defw 0
free_mb:        defw 0
total_sectors:  defs 4,0
free_sectors:   defs 4,0
querybuf:       defs 9,0

opt_del:        defb 0
opt_zero:       defb 0
opt_verify:     defb 0
opt_struct:     defb 0
cancelled:      defb 0
err_count:      defw 0
del_files:      defs 4,0
del_dirs:       defs 4,0
cnt_files:      defs 4,0
cnt_dirs:       defs 4,0

txt_fg:         defb 1
txt_bg:         defb 2
txt_row:        defb 0
txt_col:        defb 0
pc_char:        defb 0
dc_glyph:       defw 0
dc_bgbyte:      defb 0
dc_fg0:         defb 0
dc_fg1:         defb 0
dc_fg2:         defb 0
dm_row:         defb 0
dm_bgcol:       defb 0
res_fg:         defb 0
res_bg:         defb 0
bar_cells:      defb 0
prog_name_row:  defb 10
est_min:        defw 0

buf_ptr:        defw 0
linebuf:        defs 48,0
numbuf:         defs 16,0
num32:          defs 4,0
div_divisor:    defw 0
div_rem:        defw 0

input_len:      defb 0
input_buf:      defs 10,0

pathbuf:        defs 256,0
namebuf:        defs 16,0
namebuf2:       defs 16,0
dirrec:         defs 32,0
entry_attr:     defb 0
store_idx:      defb 0
depth:          defb 0
cwd_valid:      defb 0
seen_sub:       defb 0
batch_count_arr: defs MAX_DEPTH,0
proc_arr:       defs MAX_DEPTH,0
first_arr:      defs MAX_DEPTH,0
cd_i_arr:       defs MAX_DEPTH,0
cd_batch_arr:   defs MAX_DEPTH,0
dd_i_arr:       defs MAX_DEPTH,0
dd_batch_arr:   defs MAX_DEPTH,0
dd_snap_arr:    defs MAX_DEPTH*2,0

xfer_src:       defw 0
xfer_zero:      defb 0
xfer_len:       defw 0
xfer_actual:    defw 0
file_size32:    defs 4,0

zf_total:       defs 4,0
zf_written:     defs 4,0
zf_remain:      defs 4,0
zf_target:      defs 4,0
zf_file_remain: defs 4,0
zf_chunk32:     defs 4,0
zf_tmp32:       defs 4,0
zf_total_scaled: defs 4,0
zf_idx:         defb 0
zf_files:       defb 0
zf_open:        defb 0
zf_short:       defb 0
zf_last_pct:    defb 0

tempname:       defs 16,0
ms_ptr:         defw 0
ms_name:        defw 0
ms_count:       defb 0

code_end:
