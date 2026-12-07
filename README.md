# LLM Corporativa

Console web em português para consulta segura de documentos corporativos. Esta entrega inicial é uma interface estática responsiva publicada no Sites, com os fluxos principais de dashboard, conversa, documentos, áreas de trabalho, usuários e integração de IA.

## Estado atual

- A interface usa dados locais de demonstração e sinaliza claramente quando uma integração ainda está pendente.
- O chat não fabrica respostas nem fontes: enquanto o provedor RAG não estiver configurado, ele informa que a consulta está indisponível.
- Upload, convites e criação de áreas mostram o ponto de integração, mas ainda não persistem dados.
- OCR para PDFs digitalizados não está implementado.

## Próxima implementação recomendada

Migrar a interface para Next.js + TypeScript + Tailwind e conectar:

1. Supabase Auth para login, recuperação de senha e perfis.
2. Supabase Postgres com RLS para `organizations`, `profiles`, `workspaces`, `workspace_members`, `documents`, `document_events`, `conversations`, `messages`, `retrieved_sources` e `admin_audit_log`.
3. Supabase Storage privado para PDF, DOCX e TXT, com URLs assinadas e expiração curta.
4. Worker/server action para validar MIME, tamanho, organização e área de trabalho antes do upload.
5. Adaptador server-side do AnythingLLM. A consulta deve filtrar as áreas autorizadas antes da chamada e exibir apenas as fontes retornadas pelo provedor.

## Variáveis de ambiente

Copie `.env.example` para `.env.local` no app server-side e preencha os valores no ambiente de execução. Nunca coloque `SUPABASE_SERVICE_ROLE_KEY` ou `ANYTHINGLLM_API_KEY` no navegador ou no repositório.

## Documentação oficial consultada

- AnythingLLM: [API Access & Keys](https://docs.anythingllm.com/features/api) — a documentação da API fica disponível na instância em `/api/docs`.
- Supabase: [Row Level Security](https://supabase.com/docs/guides/database/postgres/row-level-security) e [Storage access control](https://supabase.com/docs/guides/storage/security/access-control).
- Um esqueleto de tabelas e políticas está em `supabase/schema.sql`. Revise e execute como migration no projeto Supabase antes de habilitar dados reais.

## Limitações conhecidas

Não há backend, autenticação ou persistência nesta versão visual. A conexão com Supabase/AnythingLLM deve ser implementada usando a documentação oficial dos serviços antes de habilitar dados reais. PDFs escaneados exigem uma integração de OCR explícita; a aplicação não deve declarar OCR concluído sem esse processamento.
