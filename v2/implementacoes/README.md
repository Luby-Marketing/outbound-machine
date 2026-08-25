# Luby Outbound Machine — UI

**Domínio:** `outboundmachine.luby.com.br`  
**Stack:** Next.js 14 App Router · Supabase SSR · shadcn/ui · Tailwind · Recharts · Vercel

---

## Setup inicial

```bash
npx create-next-app@14 outbound-machine --typescript --tailwind --app --no-src-dir
cd outbound-machine

# shadcn/ui
npx shadcn-ui@latest init
# → Style: Default | Base color: Slate | CSS variables: Yes

# Dependências
npm install @supabase/ssr @supabase/supabase-js
npm install recharts
npm install @tanstack/react-table
npm install date-fns
npm install lucide-react   # já vem com shadcn
npm install papaparse @types/papaparse  # CSV import

# shadcn components usados
npx shadcn-ui@latest add button card table badge input select
npx shadcn-ui@latest add dialog sheet tooltip progress separator
npx shadcn-ui@latest add dropdown-menu command popover
```

---

## Variáveis de ambiente

```env
# .env.local
NEXT_PUBLIC_SUPABASE_URL=https://pbvjsixlqnuzcnqahbxu.supabase.co
NEXT_PUBLIC_SUPABASE_ANON_KEY=<anon_key>
```

---

## Estrutura de arquivos

```
app/
├── layout.tsx                    # Root layout (auth check, dark mode)
├── page.tsx                      # Dashboard global
├── campaigns/
│   ├── page.tsx                  # Lista de campanhas
│   ├── new/
│   │   └── page.tsx              # Wizard: criar campanha
│   └── [id]/
│       ├── page.tsx              # Detalhe: funil + leads
│       ├── sequence/
│       │   └── page.tsx          # Sequence editor
│       └── leads/
│           └── page.tsx          # Import + gestão de leads
├── activity/
│   └── page.tsx                  # Feed global de atividades
└── settings/
    ├── email-senders/page.tsx
    ├── templates/page.tsx
    └── suppression/page.tsx

components/
├── ui/                           # shadcn gerados
├── layout/
│   ├── Sidebar.tsx
│   ├── TopBar.tsx
│   └── AuthGuard.tsx
├── dashboard/
│   ├── KpiCard.tsx
│   ├── ActivityFeed.tsx          # Realtime via Supabase
│   └── DailyChart.tsx            # Recharts LineChart
├── campaigns/
│   ├── CampaignCard.tsx
│   ├── CampaignWizard.tsx        # Multi-step form
│   ├── FunnelChart.tsx           # Funil visual
│   └── LeadsTable.tsx            # TanStack Table
├── sequence/
│   ├── SequenceEditor.tsx        # Lista vertical de steps
│   ├── StepCard.tsx
│   └── StepConfigPanel.tsx       # Sheet lateral de config
└── leads/
    ├── CsvImport.tsx
    └── FieldMapper.tsx

lib/
├── supabase/
│   ├── client.ts                 # Browser client
│   ├── server.ts                 # Server client (RSC)
│   └── types.ts                  # Tipos gerados (supabase gen types)
└── utils.ts

```

---

## Autenticação (Google OAuth com domínio @luby.com.br)

```typescript
// app/layout.tsx
import { createServerClient } from '@supabase/ssr';
import { redirect } from 'next/navigation';

export default async function RootLayout({ children }) {
  const supabase = createServerClient(/* ... */);
  const { data: { session } } = await supabase.auth.getSession();

  if (!session) redirect('/login');

  const email = session.user.email ?? '';
  if (!email.endsWith('@luby.com.br') && !email.endsWith('@nearsmarter.com')) {
    await supabase.auth.signOut();
    redirect('/login?error=unauthorized_domain');
  }

  return (
    <html lang="pt-BR">
      <body>
        <Sidebar />
        <main>{children}</main>
      </body>
    </html>
  );
}
```

```typescript
// app/login/page.tsx
'use client';
import { createBrowserClient } from '@supabase/ssr';

export default function LoginPage() {
  const supabase = createBrowserClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!
  );

  const signIn = () => supabase.auth.signInWithOAuth({
    provider: 'google',
    options: {
      redirectTo: `${window.location.origin}/auth/callback`,
      hd: 'luby.com.br',   // restringe ao domínio Luby no picker Google
    },
  });

  return (
    <div className="min-h-screen flex items-center justify-center bg-[#0D1117]">
      <div className="text-center space-y-6">
        <h1 className="text-2xl font-mono text-white tracking-tight">
          Outbound Machine
        </h1>
        <p className="text-slate-400 text-sm">luby.com.br</p>
        <button
          onClick={signIn}
          className="px-6 py-3 bg-blue-600 hover:bg-blue-500 text-white
                     font-medium rounded text-sm transition-colors"
        >
          Entrar com Google
        </button>
      </div>
    </div>
  );
}
```

---

## Dashboard (app/page.tsx) — componentes chave

```typescript
// components/dashboard/ActivityFeed.tsx
'use client';
import { createBrowserClient } from '@supabase/ssr';
import { useEffect, useState } from 'react';

const EVENT_LABELS: Record<string, { label: string; color: string }> = {
  email_sent:               { label: 'Email enviado',      color: 'text-blue-400' },
  email_replied:            { label: 'Resposta recebida',  color: 'text-green-400' },
  email_bounced_hard:       { label: 'Bounce hard',        color: 'text-red-400' },
  li_invite_sent:           { label: 'Convite enviado',    color: 'text-purple-400' },
  li_invite_accepted:       { label: 'Convite aceito',     color: 'text-green-400' },
  li_message_sent:          { label: 'Mensagem enviada',   color: 'text-purple-400' },
  li_post_screened:         { label: 'Post triado',        color: 'text-slate-400' },
  step_skipped:             { label: 'Step pulado',        color: 'text-amber-400' },
  enrollment_completed:     { label: 'Sequência concluída',color: 'text-slate-300' },
  enrollment_stopped_reply: { label: 'Parado por resposta',color: 'text-green-400' },
};

export function ActivityFeed({ campaignId }: { campaignId?: string }) {
  const [activities, setActivities] = useState<any[]>([]);

  const supabase = createBrowserClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!
  );

  useEffect(() => {
    // Fetch inicial
    const query = supabase
      .from('ob_activities')
      .select('*, ob_leads(first_name,last_name,company)')
      .order('created_at', { ascending: false })
      .limit(50);
    if (campaignId) query.eq('campaign_id', campaignId);
    query.then(({ data }) => setActivities(data ?? []));

    // Realtime subscription
    const channel = supabase
      .channel(`ob_activities${campaignId ? '_' + campaignId : ''}`)
      .on('postgres_changes', {
        event:  'INSERT',
        schema: 'public',
        table:  'ob_activities',
        filter: campaignId ? `campaign_id=eq.${campaignId}` : undefined,
      }, (payload) => {
        setActivities(prev => [payload.new, ...prev].slice(0, 50));
      })
      .subscribe();

    return () => { supabase.removeChannel(channel); };
  }, [campaignId]);

  return (
    <div className="space-y-1">
      {activities.map((a) => {
        const meta = EVENT_LABELS[a.event_type] ?? { label: a.event_type, color: 'text-slate-400' };
        const name = a.ob_leads
          ? `${a.ob_leads.first_name ?? ''} ${a.ob_leads.last_name ?? ''}`.trim()
          : a.lead_id?.slice(0, 8);
        return (
          <div key={a.id}
               className="flex items-center gap-3 py-2 border-b border-slate-800 text-sm">
            <span className={`w-40 truncate font-mono ${meta.color}`}>{meta.label}</span>
            <span className="text-slate-300 flex-1 truncate">{name}</span>
            <span className="text-slate-500 text-xs font-mono">
              {new Date(a.created_at).toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' })}
            </span>
          </div>
        );
      })}
    </div>
  );
}
```

---

## Sequence Editor (components/sequence/SequenceEditor.tsx)

```typescript
// Design: lista vertical de steps com Sheet lateral para configuração
// Não é drag-and-drop no MVP — reordenação por botões ↑↓

const STEP_ICONS: Record<string, string> = {
  email:                   '📧',
  linkedin_visit:          '👁',
  linkedin_invite:         '🤝',
  linkedin_message:        '💬',
  linkedin_inmail:         '📨',
  linkedin_react_post:     '👍',
  linkedin_comment_post:   '🗨',
  wait:                    '⏱',
  condition:               '🔀',
  end:                     '🔚',
};

const STEP_COLORS: Record<string, string> = {
  email:               'border-blue-500/40 bg-blue-500/5',
  linkedin_visit:      'border-purple-500/40 bg-purple-500/5',
  linkedin_invite:     'border-purple-500/40 bg-purple-500/5',
  linkedin_message:    'border-purple-500/40 bg-purple-500/5',
  linkedin_react_post: 'border-indigo-500/40 bg-indigo-500/5',
  wait:                'border-slate-600/40 bg-slate-800/30',
  condition:           'border-amber-500/40 bg-amber-500/5',
  end:                 'border-slate-700/40 bg-slate-800/20',
};

// Fase 2: steps LinkedIn mostrados com badge "Em breve"
const PHASE2_STEPS = new Set([
  'linkedin_visit','linkedin_invite','linkedin_message',
  'linkedin_inmail','linkedin_react_post',
  'linkedin_comment_post','linkedin_reply_comment'
]);
```

---

## Campaign Wizard (3 passos)

```
Passo 1 — Configuração
  Nome da campanha
  Timezone (dropdown)
  Agenda: dias ativos (checkboxes) + horário início/fim
  Stop on reply (toggle, default ON)
  Invite note mode (none | generic | copy)

Passo 2 — Sequência
  SequenceEditor (lista de steps)
  Sidebar de adicionar step:
    Canal: Email | LinkedIn (em breve)
    Para Email: selecionar template
    Para Wait: número de dias

Passo 3 — Senders e Review
  Email sender (dropdown de email_senders ativos)
  LinkedIn account (dropdown de li_senders ativos) [Fase 2]
  Resumo da sequência (contagem de steps por tipo)
  Botão "Criar campanha (rascunho)"
  → Redireciona para /campaigns/[id]/leads para importar leads
```

---

## CSV Import (components/leads/CsvImport.tsx)

```typescript
// Fluxo:
// 1. Upload CSV → parse com PapaParse (client-side, sem upload de arquivo)
// 2. Detecção automática de colunas (email, first_name, last_name, company, etc.)
// 3. Field mapper: coluna CSV → campo ob_leads
// 4. Preview (primeiras 5 linhas)
// 5. Validação: contar leads com email, sem email, duplicados na campanha
// 6. Botão "Importar X leads"
// 7. Batch insert em ob_leads + ob_load_campaign()

// Campos mapeáveis:
const MAPPABLE_FIELDS = [
  { key: 'email',        label: 'Email',           required: true },
  { key: 'first_name',   label: 'Primeiro nome',   required: false },
  { key: 'last_name',    label: 'Sobrenome',        required: false },
  { key: 'company',      label: 'Empresa',          required: false },
  { key: 'title',        label: 'Cargo',            required: false },
  { key: 'linkedin_url', label: 'URL LinkedIn',     required: false },
  // Demais colunas → variables JSONB automaticamente
];
```

---

## Tema visual

Design: **dark terminal-machine** — não é um consumer SaaS. É uma ferramenta de poder.

```css
/* globals.css — variáveis de tema */
:root {
  --bg-primary:    #0D1117;    /* near-black com tom azulado (GitHub dark) */
  --bg-surface:    #161B22;    /* cards e painéis */
  --bg-elevated:   #1C2128;    /* hover, selected */
  --border:        #30363D;    /* bordas sutis */

  --text-primary:  #E6EDF3;    /* texto principal */
  --text-secondary:#8B949E;    /* labels, meta */
  --text-muted:    #484F58;    /* placeholder */

  --accent-blue:   #58A6FF;    /* email, links, info */
  --accent-green:  #3FB950;    /* replied, success, accepted */
  --accent-purple: #D2A8FF;    /* LinkedIn */
  --accent-amber:  #D29922;    /* warning, skip */
  --accent-red:    #F85149;    /* error, bounce */

  --font-sans:     'Inter', system-ui, sans-serif;
  --font-mono:     'JetBrains Mono', 'Fira Code', monospace;
}

/* Uso: IDs, contadores, timestamps → font-mono */
/* Labels de status → badges coloridos (border + text, sem bg sólido) */
/* Step cards → border-left colorida por canal */
```

---

## Deployment (Vercel)

```bash
# 1. Push para GitHub
git remote add origin <repo>
git push -u origin main

# 2. Vercel
#    → Import project from GitHub
#    → Framework: Next.js (auto-detectado)
#    → Env vars: NEXT_PUBLIC_SUPABASE_URL, NEXT_PUBLIC_SUPABASE_ANON_KEY
#    → Deploy

# 3. Custom domain
#    Vercel Dashboard → Settings → Domains → Add
#    Inserir: outboundmachine.luby.com.br

# 4. DNS (no provedor da Luby — Cloudflare ou similar)
#    outboundmachine  CNAME  cname.vercel-dns.com.  TTL 300

# 5. Supabase Auth → URL Configuration
#    Site URL:             https://outboundmachine.luby.com.br
#    Redirect URLs (add):  https://outboundmachine.luby.com.br/auth/callback
```

---

## Tipos gerados (manter sincronizados)

```bash
# Regenerar após cada migration
npx supabase gen types typescript \
  --project-id pbvjsixlqnuzcnqahbxu \
  --schema public \
  > lib/supabase/types.ts
```
