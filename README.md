# ABAP SmartForms — Purchase Order Print Form (MM)

Impressão de pedido de compra com **SmartForms** do jeito que ele deve ser desenhado: a classe monta e valida **todos** os dados antes, e o formulário só posiciona valor na página. Total calculado em janela, condição escondendo linha e arredondamento decidido por formato de campo são o modo clássico de um formulário virar regra de negócio intestável — este projeto é o desenho contrário.

Projeto da trilha SAP ABAP — degrau **SmartForms / Adobe (conceitual)**, depois da base clássica, CDS, upload, BAPI, BAdI e BDC. SAP em formação, engenharia sênior: a bagagem de quem já separou serviço de template em Python (dataclass entra, Jinja só renderiza) aplicada ao vocabulário ABAP, sem se vender como experiente em SAP.

## A pergunta que ele responde

> Como imprimir um pedido de compra sem enterrar total, regra e arredondamento dentro do layout — e sem chamar a função gerada do formulário pelo nome que ela tem hoje neste sistema?

## Como funciona

```
ZMM_PO_PRINT_FORM (preview por padrão)
  → ZCL_MM_PO_FORM_READER      EKKO+LFA1, EKPO, EKET (3 SELECTs)
  → ZCL_MM_PO_FORM_DATA        valida, ordena, calcula linha/total/imposto
        achados E = aborta antes de imprimir; W = reporta e imprime
  → ZCL_MM_PO_SMARTFORM_PRINTER
        SSF_FUNCTION_MODULE_NAME resolve ZMM_PO_FORM → FM gerada
        CALL FUNCTION dinâmica (SSFCTRLOP + SSFCOMPOP + interface)
```

| Objeto | Papel |
|---|---|
| `ZCL_MM_PO_FORM_DATA` | O contrato com o formulário: snapshot → dado pronto. Validação com severidade, itens ordenados, valor de linha (`MENGE × NETPR / PEINH`, arredondado uma vez), resumo de base por código de imposto, total e conferência contra a soma de `EKPO-NETWR`. Puro, testável, zero acesso a banco |
| `ZCL_MM_PO_FORM_READER` | Único acesso a banco: `EKKO`⋈`LFA1` (janela de endereço), `EKPO` (itens com `LOEKZ`/`NETWR`), `EKET` separado (join duplicaria item com várias remessas; a data mais cedo por item é mapeada em memória) |
| `ZCL_MM_PO_SMARTFORM_PRINTER` | Driver: resolve a FM gerada via `SSF_FUNCTION_MODULE_NAME` (**nunca** hardcode de `/1BCDWB/SF...`), monta `SSFCTRLOP`/`SSFCOMPOP`, `user_settings` desligado pra default do `SU01` não sobrescrever a escolha, exceção mapeada pra resultado reportável |
| `ZMM_PO_PRINT_FORM` | Programa de impressão sob demanda, preview por padrão. Em produção quem dispara é a determinação de saída (message control/`NAST`, `ME9F`), não tela de seleção — o desenho do driver é o mesmo |

## Severidade é decisão de desenho, não detalhe

O pedido já existe e já foi salvo; imprimir não é o momento de rejulgar se ele deveria existir. Então:

- **Erro (`E`) bloqueia a impressão** — problema estrutural que geraria documento errado ou ilegível: sem itens imprimíveis, item duplicado, quantidade ≤ 0, `PEINH` ≤ 0 (valor de linha indefinido, não zero), preço negativo, unidade vazia, fornecedor/moeda ausentes.
- **Aviso (`W`) reporta e imprime o que está salvo** — estranheza de negócio que pode ser intencional: item preço zero (grátis existe), nome do fornecedor vazio no cadastro, entrega antes da data do documento, código de imposto vazio, item excluído (`LOEKZ`) fora do formulário, total calculado divergindo do armazenado além da tolerância.

Item excluído merece nota: ele **não** vai pro fornecedor, mas a exclusão é reportada — senão o total impresso diverge de uma soma ingênua de `EKPO` e ninguém sabe por quê. E a tolerância da conferência de total cresce com o número de linhas (1 centavo por linha), porque cada `NETWR` já nasce arredondado.

## O formulário em si (documentado, não criado aqui)

SmartForm é objeto de repositório criado na `SMARTFORMS`, não arquivo de código — sem sistema SAP não há layout pra versionar, e este repo não finge que há. Num sistema de prática, o formulário `ZMM_PO_FORM` se cria assim, e a interface dele é exatamente o contrato que o printer já chama:

**Interface do formulário** (import + tables, nomes idênticos aos do printer):

| Parâmetro | Tipo | Vem de |
|---|---|---|
| `IS_HEADER` | estrutura do cabeçalho | `TY_HEADER` do assembler |
| `IT_ITEMS` | tabela de itens já com `LINE_AMOUNT` | `TY_FORM_ITEMS` |
| `IT_TAX_SUMMARY` | base por código de imposto | `TY_TAX_SUMMARIES` |
| `IV_TOTAL_AMOUNT` | total do documento | calculado no assembler |

**Estrutura de páginas/janelas** (o desenho, não o desenho renderizado):

- Página `FIRST` e `NEXT` (cabeçalho repetido), janela `MAIN` com a tabela de itens — é a janela principal que pagina sozinha; item que não cabe continua na página seguinte sem código.
- Janela de endereço do fornecedor (`IS_HEADER-VENDOR_*`), janela de cabeçalho do documento (número, data, condições de pagamento `ZTERM`, Incoterms), janela de totais **depois** da `MAIN` (resumo por imposto + total + moeda).
- Nenhum cálculo em nó do formulário: campo de texto só imprime `&IT_ITEMS-LINE_AMOUNT&` com formato; condição de nó só decide exibição (ex.: esconder Incoterms vazio), nunca regra.
- Textos longos/rodapé legal via módulo de texto ou texto standard (`SO10`), não texto hardcoded no layout — trocar cláusula não deveria exigir transporte de formulário.
- Estilo (`SMARTSTYLES`) separado do formulário: fonte/parágrafo são decisão de identidade visual, não de cada formulário.

**Ativar gera a função.** É essa FM gerada que o printer resolve em runtime. Transportar o formulário pra outro sistema gera outro nome — por isso resolver, nunca hardcodar.

## SmartForms ou Adobe Forms?

| | SmartForms | Adobe Forms (SFP) |
|---|---|---|
| Layout | `SMARTFORMS`, janelas/nós | `SFP` + layout XDP (Adobe LiveCycle Designer) |
| Interface | import/tables do formulário | interface com contexto (dicionário ou XML schema) |
| Chamada | `SSF_FUNCTION_MODULE_NAME` → FM gerada | `FP_FUNCTION_MODULE_NAME`, cercado por `FP_JOB_OPEN`/`FP_JOB_CLOSE` |
| Saída | spool/preview, OTF | PDF nativo (exige ADS — Adobe Document Services) |
| Quando | formulário clássico, spool, sem ADS | PDF como documento oficial, layout pixel-perfect, formulário interativo |

Neste desenho, trocar pra Adobe substitui **só** `ZCL_MM_PO_SMARTFORM_PRINTER`: reader e assembler não mudam. É a mesma separação serviço/adaptador dos degraus de BAPI/BAdI/BDC — o formulário é um adaptador de saída, não o lugar da regra. SAPscript (o ancestral) fica só como leitura de legado: formulário novo não nasce nele.

## Estrutura

```
src/
  zcl_mm_po_form_data.clas.abap             " contrato + validação + cálculo
  zcl_mm_po_form_data.clas.testclasses.abap " 17 testes ABAP Unit
  zcl_mm_po_form_reader.clas.abap           " EKKO/LFA1, EKPO, EKET
  zcl_mm_po_smartform_printer.clas.abap     " SSF_FUNCTION_MODULE_NAME + chamada
  zmm_po_print_form.prog.abap               " driver sob demanda, preview padrão
EXPLICACAO.md                               " conceito a conceito, SQL/Python
CHANGELOG.md
abaplint.json                               " lint estático
.github/workflows/abaplint.yml              " CI: abaplint a cada push/PR
```

Nomes de arquivo no padrão abapGit, prontos para importar num sistema de prática.

## Validação — e o limite dela, dito plainamente

- Lint estático com [abaplint](https://abaplint.org): **0 issues** (local e na CI), sintaxe ABAP 7.54.
- **Nada foi executado num sistema SAP** (produtivo nem de prática): não há sistema ligado neste ambiente. CI verde significa ABAP bem-formado e parseável, **não** formulário renderizado. Os 17 testes ABAP Unit também não rodaram.
- **O formulário `ZMM_PO_FORM` não existe neste repo** porque SmartForm não é arquivo: ele está especificado acima (interface, páginas, janelas) pra ser criado na `SMARTFORMS`. Sem criá-lo, o printer falha limpo com "not found or not active" — que é o comportamento desenhado, não um acidente.
- Com um sistema de prática: importar via abapGit, criar o formulário com a interface da tabela, ativar, rodar `ZMM_PO_PRINT_FORM` em preview com um pedido real, conferir paginação com pedido longo (a `MAIN` quebra página; a janela de totais não pode ficar órfã), e rodar os 17 testes.

## Limitações conhecidas

- **Sem determinação de saída.** Nada de `NAST`/registros de condição/`ME9F`: o disparo é manual. Num projeto real, formulário de PO nasce ligado à message control (tipo de mensagem, impressora e cópias por customizing, reimpressão controlada) — aqui isso está documentado como próximo passo, não simulado.
- **Sem PDF.** SmartForms pode devolver OTF (`GETOTF`) e converter; Adobe entrega PDF nativo. Fora do escopo deste degrau: preview e spool primeiro.
- **Resumo de imposto é base, não imposto.** Alíquota mora no esquema de cálculo (condition technique), não no formulário; imprimir "imposto calculado" a partir de `MWSKZ` seria inventar número fiscal.
- **Endereço é `LFA1` direto** (nome/cidade/país), sem a estrutura de endereço central (`ADRC`/função de endereço formatado por país). Formulário real usa endereço formatado; aqui o escopo é o contrato de dados.
- **Um idioma por execução** (`SSFCTRLOP-LANGU`): formulário multilíngue exige tradução dos textos do formulário (`SE63`) e seleção de idioma do fornecedor — parâmetro existe, tradução não.

> Honestidade de escopo: projeto de estudo da trilha SAP ABAP, de quem está estudando SAP ABAP/CDS/RAP (em formação, ainda sem trabalho em SAP) com experiência prévia longa em backend Python, banco de dados e DevOps/Cloud. Não executado em sistema SAP produtivo nem de prática; nenhum layout foi renderizado.
