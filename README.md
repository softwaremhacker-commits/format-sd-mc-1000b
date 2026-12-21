# Format SD MC 1000B

Utilitário de formatação de cartão SD para o **CCE MC-1000** com a
expansão **PL48** (ROM **MC-1000B** + controlador **CH376S**),
escrito em **assembly Z80 puro**, com interface gráfica em modo
**CG6** (128×192, 4 cores) e navegação pelo teclado.

Carregado com **TLOAD** — da fita (`format-sd.wav` / `format-sd.cas`)
ou do próprio cartão (`TLOAD "FORMATSD.BIN"`).

![Menu principal](preview.png)

## O que ele faz

| Opção | Efeito |
|---|---|
| 1 Informações do cartão | Tipo FAT, tamanho, espaço livre/usado e contagem recursiva de arquivos e pastas. Não apaga nada. |
| 2 Rápida | Apaga todos os arquivos e pastas, inclusive subpastas. Mantém o tipo FAT e o rótulo do volume. |
| 3 Completa | Rápida + grava zeros em todo o espaço livre (arquivos temporários de até 512 MB), apagando os temporários no fim. |
| 4 Completa + verificação | Como a completa, mas lê de volta e confere cada byte gravado antes de apagar os temporários. |
| 5 Rápida + estrutura PL48 | Apaga tudo e cria as pastas `BASIC`, `JOGOS` e `DADOS`, com `LEIAME.TXT` na raiz. |
| 6 Só estrutura PL48 | Não apaga nada; só cria as pastas e o `LEIAME.TXT` se estiverem faltando. |
| 7 Sair para o BASIC | Reset frio para o BASIC da ROM B. |

As opções destrutivas (2 a 5) exigem digitar **SIM** e ENTER na
tela de confirmação. Durante a operação, a tecla **C** cancela
entre as etapas (o que já foi apagado não volta). No menu,
**1–7** escolhe, **ESPAÇO** move a seleção, **ENTER** confirma e
**R** relê o cartão.

![Confirmação](preview-confirmacao.png)

## Limite do hardware — leia antes

O **CH376S não tem comando de formatação**, e a escrita crua de
setor do chip **não vale para SD** (só para USB), conforme o
datasheet CH376DS1. Portanto este programa **não cria partição
nem sistema FAT novo**: ele formata **logicamente** um cartão já
em **FAT12, FAT16 ou FAT32** (até 32 GB, setor de 512 bytes),
apagando o conteúdo e, nas opções completas, zerando o espaço
livre. Cartão virgem, em exFAT ou corrompido precisa da primeira
formatação em FAT num PC; depois disso, o Format SD cuida do
restante no próprio MC-1000.

A formatação completa é **lenta**: o gargalo é o barramento do
Z80 (estimativa conservadora de ~6 MB/min). Um cartão de 8 GB
livres leva cerca de 2 horas na opção 3, e o dobro na opção 4.
A tela de confirmação mostra o tempo estimado antes de começar.

## Instalação rápida

1. Copie **`FORMATSD.BIN`** para a raiz do cartão SD (nome 8.3,
   maiúsculas).
2. Com a PL48 conectada e o cartão inserido, no BASIC da ROM B
   digite `TLOAD "FORMATSD.BIN"` e ENTER.
3. Escolha a opção no menu CG6.

Atenção: se carregar do próprio cartão e formatar, o
`FORMATSD.BIN` também é apagado (o programa continua rodando da
RAM). Para manter o utilitário no cartão depois, copie o arquivo
de volta ou carregue pela fita.

O manual completo de uso e instalação está em
[MANUAL.md](MANUAL.md).

## Arquivos

| Arquivo | Uso |
|---|---|
| `FORMATSD.BIN` | Copiar para a raiz do cartão; `TLOAD "FORMATSD.BIN"` |
| `format-sd.wav` | Fita WAV em velocidade normal (hardware real); `TLOAD` |
| `format-sd-fast.wav` | Fita WAV rápida (emulador); `TLOAD` |
| `format-sd.cas` | Fita CAS; `TLOAD` |
| `format-sd.bin` | Bloco cru org `$0100` (ferramentas/emulador) |
| `src/format-sd.asm` | Fonte assembly Z80 completo e comentado |
| `MANUAL.md` | Manual de uso e instalação |
| `preview*.png` | Telas CG6 renderizadas da VRAM |

## Desenvolvimento

- Fonte único em `src/format-sd.asm` (z88dk-z80asm), bloco em
  `$0100`, entrada em `$0200`, modo de jogo, sem IRQ da ROM:
  teclado pela rotina `KEY` da ROM (teclado nativo e PS/2 da
  ROM B), CH376S por polling nas portas `$08`/`$09`.
- `python3 build.py` monta e gera BIN/CAS/WAV/ZIP.
- `tests/test_format_sd.py` roda a ROM B real em emulador Z80 com
  CH376 simulado (FAT em memória): menu, informações,
  cancelamento, rápida, estrutura, completa com verificação,
  lote grande, sem cartão, sem chip e saída — 17/17.

Preparado por Marcelo Coelho Silva
