# Changelog

## 0.1.0 — 2026-12-31

- Degrau 10 da escada de cobertura SAP ABAP: SmartForms / Adobe conceitual.
- `ZCL_MM_PO_FORM_DATA`: contrato de dados do formulário — validação com severidade (estrutural bloqueia, negócio avisa), itens ordenados, valor de linha com `PEINH`, resumo de base por código de imposto, total conferido contra `EKPO-NETWR` com tolerância por linha, item excluído fora do formulário com aviso.
- `ZCL_MM_PO_FORM_READER`: `EKKO`⋈`LFA1`, `EKPO` e `EKET` em três SELECTs; data de entrega mais cedo mapeada em memória pra JOIN não duplicar item.
- `ZCL_MM_PO_SMARTFORM_PRINTER`: resolve a FM gerada via `SSF_FUNCTION_MODULE_NAME` (nunca hardcode de `/1BCDWB/SF...`), `SSFCTRLOP`/`SSFCOMPOP`, `user_settings` desligado, exceções mapeadas.
- `ZMM_PO_PRINT_FORM`: driver sob demanda com preview por padrão; determinação de saída (`NAST`/`ME9F`) documentada como gatilho real, não simulada.
- Formulário `ZMM_PO_FORM` especificado (interface, páginas, janelas) pra criar na `SMARTFORMS`; comparativo SmartForms × Adobe com troca isolada no printer.
- 17 testes ABAP Unit escritos (não executados — sem sistema SAP); abaplint 0 issues.
