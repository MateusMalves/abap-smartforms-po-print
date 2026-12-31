# Explicação — SmartForms / Adobe, ancorado em SQL e Python

Roteiro pra replicar sozinho. A ideia central: **formulário é template, não serviço**. Tudo que é regra, cálculo e validação mora em classe testável; o layout só recebe dado pronto e posiciona na página. Quem inverte isso descobre o problema no primeiro total errado que nenhum teste consegue reproduzir.

## O mapa mental (Python/SQL → ABAP)

| Você já conhece | No formulário SAP |
|---|---|
| Dataclass/Pydantic que entra no template | Interface do formulário: `IS_HEADER`, `IT_ITEMS`, `IV_TOTAL_AMOUNT` |
| Jinja2/WeasyPrint renderizando HTML→PDF | SmartForm gerando spool/preview; Adobe (SFP+XDP+ADS) gerando PDF |
| Serviço que monta o DTO e valida | `ZCL_MM_PO_FORM_DATA` (assembler puro) |
| Repository/ORM que busca o documento | `ZCL_MM_PO_FORM_READER` (único SELECT do projeto) |
| Resolver template pelo nome em runtime | `SSF_FUNCTION_MODULE_NAME`: formulário → FM gerada |
| `print_options` (destino, cópias) | `SSFCOMPOP`; modo de execução em `SSFCTRLOP` |
| Fila de impressão / spool do SO | Spool do SAP (`SP01`): destino, cópias, retenção, reimpressão |
| Webhook/evento que dispara o e-mail com PDF | Determinação de saída: message control (`NAST`) dispara o driver ao salvar |
| CSS separado do HTML | Estilo `SMARTSTYLES` separado do formulário |
| i18n do template | Idioma do formulário (`LANGU`) + tradução de textos (`SE63`) |

## Passo a passo da replicação

### 1. Comece pelo contrato, não pelo layout

Defina primeiro o que o formulário recebe — aqui, os tipos do `ZCL_MM_PO_FORM_DATA`. Repare no que **não** está no contrato: nenhuma função, nenhuma referência a tabela do standard, nenhum campo "pra calcular no layout". `LINE_AMOUNT` já vem calculado, `TOTAL_AMOUNT` idem, o resumo por imposto já vem agrupado.

Em Python seria a diferença entre passar `{"items": [...], "total": 50.00}` pro Jinja e passar o objeto ORM deixando o template somar. A segunda versão funciona até o dia em que o total do PDF diverge do total da tela e ninguém sabe qual dos dois somou errado.

### 2. Severidade: imprimir não é salvar

O assembler separa `E` (bloqueia) de `W` (reporta e imprime). O raciocínio: o pedido já passou pela validação de salvamento (`ME21N`/BAPI, degrau do BAdI). O formulário que se recusa a imprimir por preço zero está rejulgando uma decisão do comprador; o que imprime item excluído está cometendo um erro novo. Estrutural bloqueia, negócio avisa.

Equivalência: é o `validate()` que retorna `errors` e `warnings` separados no seu ingest — a decisão de quem bloqueia é do chamador, e aqui o chamador é um driver de impressão, não um gate de salvamento.

### 3. O reader: três SELECTs, nenhum JOIN que duplica

`EKKO`⋈`LFA1` pro cabeçalho, `EKPO` pros itens, `EKET` separado pras datas. O ponto de ensino é o `EKET`: item com três remessas programadas viraria três linhas num JOIN ingênuo, e o formulário imprimiria o item três vezes com o total triplicado. Ler separado e mapear a data mais cedo em memória (tabela hashed por `EBELP`) é o mesmo cuidado de quem já viu JOIN multiplicar linha em SQL e aprendeu a agregar antes de juntar.

Repare também que o reader **não filtra** item excluído: ele passa `LOEKZ` adiante e quem exclui é o assembler, com aviso. Regra em um lugar só, testável sem banco.

### 4. A chamada: resolver, nunca hardcodar

```abap
CALL FUNCTION 'SSF_FUNCTION_MODULE_NAME'
  EXPORTING formname = 'ZMM_PO_FORM'
  IMPORTING fm_name  = lv_fm
  EXCEPTIONS no_form = 1 no_function_module = 2 OTHERS = 3.

CALL FUNCTION lv_fm
  EXPORTING control_parameters = ls_control   " SSFCTRLOP
            output_options     = ls_output    " SSFCOMPOP
            user_settings      = abap_false
            is_header          = ...          " interface
            it_items           = ...
  EXCEPTIONS formatting_error = 1 internal_error = 2
             send_error = 3 user_canceled = 4 OTHERS = 5.
```

Ativar um SmartForm gera uma função com nome `/1BCDWB/SF` + número. Esse nome é detalhe de implementação daquele sistema: outro sistema, outra geração, outro nome. Chamar o nome gerado direto é o equivalente a importar módulo pelo caminho do `.pyc` — funciona na sua máquina e quebra no transporte. `SSF_FUNCTION_MODULE_NAME` é o import pelo nome lógico.

`user_settings = abap_false` é o outro detalhe que separa: sem isso, default de spool do usuário (`SU01`) pode sobrescrever destino/cópias que o programa escolheu. Configuração implícita vencendo escolha explícita é bug em qualquer stack.

### 5. Anatomia do formulário (o que você criaria na SMARTFORMS)

- **Interface**: os quatro parâmetros do contrato. Nome aqui = nome no printer, caractere a caractere.
- **Páginas** `FIRST`/`NEXT`: primeira página pode ter janela de endereço maior; as seguintes repetem cabeçalho enxuto. A transição é automática quando a `MAIN` estoura.
- **Janela `MAIN`**: a única que pagina. Tabela de itens dentro dela, com cabeçalho de tabela repetindo a cada página. Janela fora da `MAIN` tem tamanho fixo — total que não cabe simplesmente não aparece, por isso a janela de totais vai depois da `MAIN` e o teste com pedido longo importa.
- **Nós**: texto (com campos `&...&`), tabela, loop, condição, alternativa. Condição de nó é pra exibição ("só mostra Incoterms se preenchido"), não pra regra — se a condição decide valor, ela está no lugar errado.
- **Global definitions**: variáveis do formulário. Armadilha clássica é acumular total aqui em código de inicialização/loop. Neste desenho não há o que acumular: chegou pronto.
- **Estilo** (`SMARTSTYLES`): parágrafos e fontes compartilhados entre formulários.

### 6. Adobe Forms: o que muda e o que não muda

Adobe é a rota moderna quando PDF é o documento oficial: interface na `SFP` com contexto (estrutura do dicionário ou schema XML), layout XDP desenhado no LiveCycle Designer, processamento no ADS (servidor Java — dependência de infraestrutura que SmartForms não tem), chamada cercada por `FP_JOB_OPEN`/`FP_JOB_CLOSE` e `FP_FUNCTION_MODULE_NAME` no meio, saída PDF (inclusive formulário interativo/preenchível).

O que não muda: reader, assembler, contrato, severidades, testes. Só o printer é substituído. Se trocar a tecnologia de formulário obriga a reescrever regra, o desenho estava errado — essa é a prova prática da separação.

SAPscript é o ancestral (formulário + programa de impressão com `OPEN_FORM`/`WRITE_FORM`/`CLOSE_FORM`): você vai lê-lo em legado, não criar formulário novo nele.

### 7. Como isso dispara em produção (determinação de saída)

Ninguém imprime PO rodando relatório. O fluxo real: salvar/liberar o pedido gera um registro de mensagem (`NAST`) pela determinação de saída (registros de condição: tipo de documento, fornecedor, organização de compras → tipo de mensagem, meio, impressora, cópias, momento de envio). O programa driver configurado no customizing (`NACE`) recebe o registro, lê o documento, chama o formulário e atualiza o status da mensagem; `ME9F` é a transação de processar/reimprimir mensagens. Reimpressão controlada e log de saída são requisitos de auditoria, não enfeite.

Este projeto entrega o driver sem o gatilho: tela de seleção no lugar do registro `NAST`. Ligar o gatilho é customizing + adaptar a entrada do programa — documentado no README como limitação, não simulado.

## O que conferir num sistema de prática (quando tiver um)

1. Importar via abapGit e rodar os 17 testes ABAP Unit.
2. Criar `ZMM_PO_FORM` na `SMARTFORMS` com a interface do README, ativar e conferir que a FM gerada resolve pelo printer.
3. Preview com pedido curto e com pedido de 100+ itens: paginação da `MAIN`, cabeçalho de tabela repetindo, janela de totais sem ficar órfã.
4. Pedido com item excluído e item preço zero: aviso no log, formulário sem o excluído, total conferindo.
5. Imprimir pra spool e conferir em `SP01` (destino, cópias, título); testar formulário inexistente pra ver a falha limpa.
6. Se houver ADS: recriar como Adobe na `SFP` reaproveitando o mesmo assembler, trocando só o printer.

## Resumo de uma frase

Formulário é template com interface tipada: monte e valide tudo em classe testável, resolva a função gerada pelo nome lógico, deixe o layout só posicionar — e troque SmartForms por Adobe sem tocar numa regra.
