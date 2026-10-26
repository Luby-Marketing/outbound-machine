---
description: Campanha a partir das conexões de 1º grau — cruza a rede de um perfil com uma oferta, duas revisões em planilha, e só então dispara.
argument-hint: "[perfil e/ou oferta, opcional]"
---

Invoque a skill **campanha-conexoes** (plugin `outbound-campaigns`) e conduza a análise da rede de ponta a
ponta: **perfil e oferta → ler a rede → ler os perfis e o site das empresas (custo e tempo antes) → quem não
pode entrar → nota → planilha 1 (quem serve) → cartão de voz → mensagens → planilha 2 (o que vai ser dito) →
campanha pausada → resumo → "sim" → no ar**. Se já existe uma análise em andamento, ofereça continuar de onde parou.

⚠️ **Nenhuma etapa avança sem um "sim" explícito**, a planilha nunca passa pela conversa (vai e volta por
arquivo), e a campanha só vai ao ar depois do resumo inteiro, com a conferência das mensagens certa.
**Mensagem enviada no LinkedIn não volta.** Também mantém o catálogo de ofertas (cadastrar, editar, tirar).

Perfil / oferta / contexto (se houver): $ARGUMENTS
