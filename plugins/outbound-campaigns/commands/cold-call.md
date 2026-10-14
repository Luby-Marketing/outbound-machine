---
description: Gerar a lista de ligação (cold call) do comercial — por engajamento real, em planilha ou painel.
argument-hint: "[br|us, opcional]"
---

Invoque a skill **lista-cold-call** (plugin `outbound-campaigns`) para gerar a lista de ligação do comercial: as
pessoas que deram sinal real de interesse nas campanhas nos últimos 30 dias, da mais quente para a mais fria.
Fluxo: **ler a fila** (uma consulta) → **mostrar como a pontuação funciona**, no topo da primeira resposta →
**resumo** em português (pessoas por faixa e janela, por mercado, novas,
que subiram de faixa, com e sem telefone, com ponto de atenção) e os dois avisos fixos → **perguntar o
formato** (planilha ou painel, os dois em arquivo na pasta da sessão) → **entregar**, conferido contra o
banco → **perguntar** se registra a lista como entregue.

⚠️ **O registro só acontece depois do "sim"** e do nome de quem opera — sem isso, a lista vale como prévia e
nada é gravado. A lista tem dado pessoal: nada é publicado, nem o painel, e nunca por link público. Esta
skill não busca telefone e não registra o resultado das ligações.

Mercado (`br` ou `us`; vazio = os dois; qualquer outra coisa, pergunte): $ARGUMENTS
