# Evidências do QA de 14/10/2026

O que o [`qa_report.md`](../qa_report.md) cita. **Nenhum dado de pessoa real:** as capturas são do conjunto
fictício de `03_testes/` (sites `.example`), as rodadas da skill trazem só contagens e nomes de arquivo, e o
`resultado-e2e.json` traz do painel real só contagens e ids de regra do axe.

| Arquivo | O que é |
|---|---|
| `01`…`12-*.png` | Capturas do painel fictício (Playwright no Edge): temas claro e escuro, 1280 / 375 / 320 px, foco de teclado, Top 50, estados vazio e de recusa, espaçamento de texto ampliado |
| `resultado-e2e.json` | As 57 conferências do script `e2e_painel.mjs`, com o detalhe de cada uma (a K03 e a V-espacamento falharam no script e foram refeitas; ver o relatório, seção 5 e O1) |
| `rodadas/*.md` | O texto que a skill escreveu nas cinco rodadas reais, turno a turno |
| `scripts/` | Os scripts do QA: `rodada.sh` (roda a skill por `claude -p --plugin-dir`), `confere_csv.py` e `confere_painel.py` (auditam a planilha e o painel gerados sem imprimir dado pessoal), `e2e_painel.mjs` e `espacamento.mjs` (Playwright + axe-core) |

Os scripts apontam para caminhos desta máquina (o Playwright do cache do `npx`, o `axe.min.js` de outro projeto
local e o Edge instalado). Para rodar em outra máquina, troque os dois caminhos do topo de `e2e_painel.mjs`.
Rodar de novo: regere `03_testes/` numa cópia e passe a pasta da cópia, a pasta de evidências e, se quiser, o
caminho de um painel real gerado pela skill.
