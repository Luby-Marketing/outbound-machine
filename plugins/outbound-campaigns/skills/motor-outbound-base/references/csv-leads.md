# Contrato do CSV → `ob_leads`

Caminho **genérico** de audiência: os leads entram direto em `ob_leads` (com `people_id` NULL). Não passam
por `people`/`offer_*` (isso é só da Talent Pool).

## Colunas do CSV

O script reconhece estes cabeçalhos (case-insensitive, com sinônimos PT/EN):

| Coluna | Cabeçalhos aceitos (exemplos) | Obrigatório? |
|---|---|---|
| `first_name` | first_name, firstname, nome, primeiro_nome | recomendado |
| `last_name` | last_name, sobrenome, surname | recomendado |
| `email` | email, e-mail, mail | **se o canal usa e-mail** |
| `linkedin_url` | linkedin_url, linkedin, profile_url | **se o canal usa LinkedIn** |
| `company` | company, empresa, organization | recomendado |
| `title` | title, cargo, job_title, role | recomendado |
| `domain` | domain, domínio, website, site | opcional (vira `{domain}` na copy) |

**Qualquer outra coluna** vira uma chave em `variables` (jsonb) e fica disponível na copy como `{aquela_chave}`
(ex.: uma coluna `gancho` → `{gancho}`). Ótimo para personalização por lead.

## ⭐ BLOCO CANÔNICO — mostre ISTO ao usuário (não improvise)

> **Reproduza este bloco**, trocando só o exemplo de CSV pelo do canal da campanha. Ele é igual nas skills de
> **criar** e de **adicionar leads** — as duas divergiam quando cada uma escrevia do seu jeito, e a versão
> pobre deixava o usuário sem saber de duas coisas úteis (cabeçalho em português e **coluna extra vira
> variável da copy**).

---

**O que a planilha (CSV) precisa ter**

Como é campanha de **\<e-mail / LinkedIn / e-mail + LinkedIn\>**, \<a coluna obrigatória do canal\> é
obrigatória — sem ela a pessoa fica de fora. As outras ajudam a personalizar a mensagem.

*(escolha o exemplo conforme o canal DESTA campanha)*

```csv
# campanha de E-MAIL
first_name,last_name,email,company,title,domain
Ana,Silva,ana@empresa.com,Empresa X,CTO,empresa.com
João,Souza,joao@acme.io,Acme,VP Engenharia,acme.io
```
```csv
# campanha de LINKEDIN
first_name,last_name,linkedin_url,company,title
Ana,Silva,https://linkedin.com/in/anasilva,Empresa X,CTO
João,Souza,https://linkedin.com/in/joaosouza,Acme,VP Engenharia
```
```csv
# campanha MULTICANAL (as duas obrigatórias)
first_name,last_name,email,linkedin_url,company,title,domain
Ana,Silva,ana@empresa.com,https://linkedin.com/in/anasilva,Empresa X,CTO,empresa.com
João,Souza,joao@acme.io,https://linkedin.com/in/joaosouza,Acme,VP Engenharia,acme.io
```

- **Obrigatória:** `email` (endereço válido) · `linkedin_url` · **ou as duas, se for multicanal**.
- **Recomendadas** (personalizam a copy): `first_name`, `last_name`, `company`, `title`, `domain`.
- **Cabeçalhos podem ser em PT** (`nome`, `sobrenome`, `empresa`, `cargo`, `domínio`) **ou EN** — tanto faz.
- ⭐ **Qualquer coluna a mais vira variável na copy.** Ex.: uma coluna `gancho` fica disponível como
  `{gancho}` na mensagem. **Ofereça isso ativamente** — é a forma mais barata de personalizar de verdade:
  *"se você tiver uma observação por pessoa (um gancho, um sinal de compra), põe numa coluna extra que eu uso
  na mensagem."*
- Tenho um **arquivo-modelo pronto** (`assets/modelo-leads.csv`) para você só preencher — quer que eu mande?

E quando estiver pronto, **me manda a planilha** (CSV) que eu valido, mostro quantas entram / quantas ficam de
fora e por quê, e daí subo para a campanha.

---

## Regra de cobertura (obrigatoriedade por canal)

Definida pelos canais que a **campanha** usa (decisão do time — multicanal exige os dois):

- Campanha **e-mail** → `email` obrigatório e válido.
- Campanha **LinkedIn** → `linkedin_url` obrigatório e válido (contém `linkedin.com/in/` ou `/company/`).
- Campanha **multicanal** → **`email` E `linkedin_url`** obrigatórios. Leads sem os dois são **rejeitados**
  (separados no relatório), não carregados.

## Como rodar

> ⚠️ **A INGESTÃO OFICIAL É O ENDPOINT SERVER-SIDE `ob-ingest-leads` — veja `ingestao-leads-endpoint.md`.**
> É ele que sobe o arquivo (**só CSV** — XLSX/Excel deve ser exportado como CSV antes), valida, deduplica
> contra a base e matricula, **sem passar os dados pelo seu contexto** (gerar `INSERT`s inline estourava o
> "tamanho máximo da mensagem" e não escala).
> O script Python abaixo é **legado / uso local** (só valida e gera `.sql`); **não** é o caminho das skills.
> As REGRAS DE FORMATO acima (colunas, sinônimos, obrigatórios por canal) continuam valendo — o endpoint usa
> exatamente as mesmas.

O script fica na **raiz do plugin**, em `scripts/csv_to_ob_leads.py`. A skill que te chamou informa o caminho
relativo (normalmente `../../scripts/csv_to_ob_leads.py` a partir do diretório da skill):

```bash
python <caminho>/csv_to_ob_leads.py <ARQUIVO.csv> --channels <email|linkedin|both> --batch-label <rotulo> --out <saida.sql>
```

- `--channels`: define o que é obrigatório (bata com os canais da campanha).
- `--batch-label`: um rótulo único do lote (ex.: `acme-2026-07`). Ele vai em `variables._src` e é o que o
  loader usa para selecionar exatamente estes leads: `... where variables->>'_src'='<rotulo>'`.

O script **não toca no banco**. Ele:
1. valida cobertura, formato de e-mail, formato de URL de LinkedIn, e **dedup dentro do arquivo**;
2. imprime um **relatório** (válidas × rejeitadas + motivos);
3. escreve um `.sql` com `INSERT`s em lote em `public.ob_leads`.

## Depois de gerar o SQL

1. **Mostre o relatório ao usuário** e confirme (especialmente o nº de rejeitadas e por quê).
2. Rode o `.sql` via `execute_sql` (insere os `ob_leads`).
3. Siga para o load na `sql-receitas.md §6` (dry-run → real), selecionando por `variables->>'_src'`.

## Notas

- **Dedup entre campanhas / re-inserção:** o script deduz dentro do arquivo. O `ob_load_campaign` ignora
  quem está `do_not_contact/hard_bounced/unsubscribed` e **deduplica POR PESSOA dentro da campanha**
  (23/07): mesmo `lead_id`, mesmo **e-mail** (ignorando maiúsculas/espaços), mesma **URL de LinkedIn**
  (normalizada: sem `https://`, `www.`, barra final ou `?query`) ou mesmo `people_id` ⇒ pula e conta em
  **`skipped_pessoa_duplicada`** no retorno. ⇒ **subir dois lotes com sobreposição na MESMA campanha é
  seguro** — ninguém recebe a cadência duas vezes. Antes disso, o dedup era só por `lead_id` e a mesma
  pessoa vinda em 2 CSVs era contatada 2×, em silêncio. **Mostre esse número ao usuário** quando > 0.
  Inserir a mesma pessoa em campanhas DIFERENTES cria linhas `ob_leads` distintas e é permitido —
  o motor não impede a mesma pessoa em 2 campanhas ao mesmo tempo (decisão de quem opera).
- **Supressão global:** o motor checa `ob_suppression` na hora do envio (não no load). Se o usuário tem uma
  lista de supressão, vale filtrar antes.
- **CSV grande:** o script já quebra em lotes de 500 linhas por `INSERT`. Rode o `.sql` em partes se for enorme.
