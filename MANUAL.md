# Manual de uso e instalação — Format SD MC 1000B

Utilitário de formatação de cartão SD para o CCE MC-1000 com a
expansão PL48 (ROM MC-1000B + CH376S), em assembly Z80, com
interface gráfica CG6 e navegação pelo teclado.

Preparado por Marcelo Coelho Silva

---

## 1. O que você precisa

- CCE MC-1000 com a expansão **PL48** conectada (ROM MC-1000B,
  48 KB de RAM, CH376S nas portas `$08`/`$09`).
- Cartão microSD de **até 32 GB**, já formatado em **FAT12,
  FAT16 ou FAT32** (setor de 512 bytes). Uso normal: SDHC de
  4 a 32 GB em FAT32.
- Um dos arquivos da distribuição (seção 3).

## 2. Limite do hardware — o que "formatar" significa aqui

O controlador **CH376S não possui comando de formatação**, e os
comandos de leitura/escrita crua de setor do chip **não funcionam
para cartão SD** (só para dispositivos USB), conforme o datasheet
CH376DS1 do fabricante. Com isso, nenhum programa rodando na
PL48 consegue criar partição nem sistema de arquivos FAT novo
num cartão virgem.

O Format SD faz, portanto, a **formatação lógica** completa que
o hardware permite, sobre um cartão já em FAT12/16/32:

- apaga todos os arquivos e pastas, recursivamente;
- opcionalmente grava zeros em todo o espaço livre, para que o
  conteúdo antigo não seja recuperável por leitura do espaço
  livre;
- opcionalmente lê de volta e verifica cada byte gravado;
- opcionalmente recria a estrutura de pastas da PL48.

O que é **preservado** em todas as opções: a partição, o tipo
FAT (12/16/32) e o rótulo do volume.

Cartão virgem, formatado em exFAT (64 GB ou mais) ou com o
sistema de arquivos corrompido **não monta** no CH376S: faça a
primeira formatação em FAT32 num PC (cartão de até 32 GB) e
depois use o Format SD normalmente.

Se o cartão tiver duas partições, a PL48 enxerga só a primeira
partição FAT; é ela que o programa formata.

## 3. Instalação

### 3.1 Pelo cartão SD (recomendado)

1. Num PC, copie o arquivo **`FORMATSD.BIN`** para a **raiz** do
   cartão SD. Mantenha o nome exatamente assim (8.3, maiúsculas).
2. Insira o cartão na PL48 e ligue o MC-1000.
3. No BASIC da ROM B, digite:

   ```
   TLOAD "FORMATSD.BIN"
   ```

4. O menu CG6 aparece. Escolha a opção (seção 4).

> **Atenção:** o programa carrega para a RAM e roda de lá. Se
> você formatar o cartão do qual ele foi carregado, o
> `FORMATSD.BIN` também será apagado — isso é normal e o
> programa continua até o fim. Para usar de novo depois, copie o
> arquivo de volta para o cartão ou carregue pela fita.

### 3.2 Pela fita (WAV/CAS)

1. Monte a fita `format-sd.wav` (velocidade normal, hardware
   real), `format-sd-fast.wav` (rápida, emulador) ou
   `format-sd.cas`, conforme o seu equipamento.
2. No BASIC, digite `TLOAD` e aperte o PLAY do gravador (ou do
   emulador). A tela fica parada enquanto a máquina escuta a
   fita; ao fim da carga, o menu CG6 aparece.

Carregar com TLOAD **apaga o programa BASIC que estiver na
memória**. Salve antes o que precisar. Se houver arquivos do SD
abertos no BASIC (`PR#3`/`PR#4`), feche com `EXIT` antes de
carregar.

### 3.3 Arquivos da distribuição

| Arquivo | Uso |
|---|---|
| `FORMATSD.BIN` | Copiar para a raiz do cartão; `TLOAD "FORMATSD.BIN"` |
| `format-sd.wav` | Fita WAV normal (hardware); `TLOAD` |
| `format-sd-fast.wav` | Fita WAV rápida (emulador); `TLOAD` |
| `format-sd.cas` | Fita CAS; `TLOAD` |
| `format-sd.bin` | Bloco cru org `$0100`, para ferramentas |
| `src/format-sd.asm` | Fonte assembly Z80 |
| `MANUAL.md` | Este manual |
| `preview*.png` | Telas do programa |

## 4. Uso

### 4.1 Menu principal

A linha superior mostra o cartão detectado (tipo FAT, tamanho e
espaço livre, em MB inteiros) ou o erro de montagem. Abaixo, as
sete opções; a descrição da opção selecionada aparece no meio da
tela.

| Tecla | Ação |
|---|---|
| `1` a `7` | Escolhe e entra na opção |
| `ESPAÇO` | Move a seleção para a próxima opção |
| `ENTER` | Entra na opção selecionada |
| `R` | Relê o cartão (troca de cartão, erro de montagem) |

### 4.2 As opções

**1 — Informações do cartão.** Mostra tipo FAT, tamanho, espaço
livre e usado, e conta recursivamente arquivos e pastas (o
caminho atual aparece durante a contagem). Não apaga nada.
Nomes são 8.3: arquivo criado no PC com nome longo aparece pelo
apelido curto gerado pelo FAT (ex.: `RELATO~1.TXT`).

**2 — Rápida.** Apaga todos os arquivos e pastas do cartão,
inclusive subpastas, em lotes, mostrando o item atual, os
contadores e os erros. Arquivos somente-leitura têm o atributo
limpo automaticamente antes da tentativa de apagar. Mantém tipo
FAT e rótulo. É a formatação do dia a dia: segundos a poucos
minutos, conforme a quantidade de arquivos.

**3 — Completa.** Faz a rápida e depois grava **zeros em todo o
espaço livre**, usando arquivos temporários `Z0000001.TMP`,
`Z0000002.TMP`... de até 512 MB cada (limite prático do chip por
arquivo), que são apagados no fim. O conteúdo antigo deixa de
ser recuperável pela leitura do espaço livre. Mostra barra e
percentual.

**4 — Completa + verificação.** Como a 3, mas depois de gravar
lê cada temporário de volta e confere que todos os bytes são
zero, antes de apagá-los. Se algum byte divergir, a operação
para com erro `$FE` e os temporários são apagados.

**5 — Rápida + estrutura PL48.** Apaga tudo e cria as pastas
`BASIC`, `JOGOS` e `DADOS` e o arquivo `LEIAME.TXT` na raiz,
deixando o cartão pronto para uso na PL48.

**6 — Só estrutura PL48.** Não apaga nada. Cria as pastas e o
`LEIAME.TXT` apenas se estiverem faltando; conteúdo existente,
inclusive um `LEIAME.TXT` seu, é preservado. Confirmação simples
com `S`/`N`.

**7 — Sair para o BASIC.** Reset frio: volta ao BASIC da ROM B
com a memória limpa. Nada é apagado do cartão.

### 4.3 Confirmação das opções destrutivas

As opções 2 a 5 mostram uma tela de confirmação com o aviso, o
tempo estimado (opções 3 e 4) e pedem para **digitar `SIM` e
apertar ENTER**. Qualquer outra coisa seguida de ENTER cancela e
volta ao menu. `DEL` corrige a digitação.

### 4.4 Durante a operação

- A tela mostra a fase atual, o arquivo/pasta/temporário em
  andamento, contadores de apagados e erros, e barra de
  progresso nas fases de zeros e verificação.
- A tecla **`C`** cancela entre as etapas. Na fase de zeros, os
  temporários são fechados e apagados antes de voltar ao menu.
  **O que já foi apagado não volta**, mesmo cancelando.
- **Não retire o cartão nem desligue** durante a operação. Se
  acontecer, o cartão pode ficar com o sistema de arquivos
  inconsistente e precisar de formatação no PC.

### 4.5 Tempo estimado das opções completas

O gargalo é o barramento do Z80 transferindo byte a byte para o
CH376S. A estimativa do programa é conservadora, ~6 MB/min:

| Espaço livre | Opção 3 (aprox.) | Opção 4 (aprox.) |
|---|---|---|
| 1 GB | 3 h | 6 h |
| 4 GB | 11 h | 22 h |
| 8 GB | 22 h | 44 h |
| 16 GB | 44 h | 88 h |
| 32 GB | 88 h | 176 h |

Na prática, as opções 3 e 4 fazem sentido para cartões pequenos
ou quando o apagamento seguro é realmente necessário. Para o uso
normal, a opção 2 (ou 5) resolve em segundos.

## 5. Erros e códigos

Quando uma operação para por erro, a tela mostra o código de
status do CH376S em hexadecimal:

| Código | Significado |
|---|---|
| `$82` | Cartão não inserido/desconectado |
| `$84` | Setor diferente de 512 bytes (não suportado) |
| `$92` | Tipo de partição não suportado |
| `$A1` | Não formatado ou BPB inválido — formate em FAT no PC |
| `$B1` | Disco cheio durante a gravação de zeros |
| `$1F` | Falha de operação do cartão |
| `$FE` | Verificação encontrou byte diferente de zero |
| `$FF` | Timeout de comunicação com o CH376S |

Se o menu mostrar "CH376S NAO DETECTADO NA PL48", confira se a
expansão está conectada. Se mostrar "CARTAO NAO MONTADO", confira
o cartão (inserido, FAT12/16/32, até 32 GB) e aperte `R` para
reler.

Erros isolados ao apagar itens (por exemplo, pasta profunda
demais) são contados na tela e a operação continua; se um lote
inteiro não fizer progresso, a operação para com erro para não
girar em falso.

## 6. Limites conhecidos

- Profundidade máxima de pastas na recursão: 12 níveis; caminho
  máximo de 220 caracteres. Itens além disso contam como erro e
  não são apagados.
- Nomes 8.3 em maiúsculas; nomes longos do PC são tratados pelo
  apelido curto do FAT.
- Tamanhos na tela são em MB inteiros (truncados).
- O programa roda com interrupções desligadas e polling do
  CH376S; o teclado é lido pela rotina `KEY` da ROM, que atende
  o teclado nativo e o PS/2 da ROM B.

## 7. Para quem programa

- Fonte único: `src/format-sd.asm`, assembly Z80 para
  z88dk-z80asm, bloco org `$0100`, entrada `$0200`, modo de jogo,
  CG6 com fonte 3×5 própria (célula 4×8, 32×24 caracteres).
- CH376S por polling nas portas `$08` (dados) e `$09`
  (comando/status): `CHECK_EXIST`, `SET_USB_MODE` 3,
  `DISK_MOUNT`, enumeração com `FILE_OPEN "*"`/`FILE_ENUM_GO`,
  `FILE_ERASE`, `DIR_CREATE`, `BYTE_WRITE`/`BYTE_READ` com
  `OTIR`/`INIR` nos blocos, `DISK_QUERY` para capacidade e
  espaço livre.
- Apagar/contar recursivo com lotes de 32 entradas por nível em
  quadros de RAM (`$4000` em diante), reenumerando a cada lote —
  o CH376S só mantém um contexto de enumeração por vez.
- Build: `python3 build.py`. Testes:
  `tests/test_format_sd.py` (ROM B real em emulador Z80 + CH376
  simulado com FAT em memória, 17 verificações) e
  `tests/render_previews.py` (telas a partir da VRAM).

Preparado por Marcelo Coelho Silva
