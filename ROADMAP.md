# ROADMAP — fila de trabalho do CodeWalk v2

> **Único arquivo que o owner precisa ler.** `avançar` executa a primeira linha aberta, de cima para baixo. Ao concluir, o agente apaga a linha; o git guarda o histórico. Os detalhes e o critério de pronto ficam em cada Issue. Comandos: [`AGENTS.md`](AGENTS.md).

Ordem aprovada pelo owner em 2026-11-05: UI/UX primeiro, depois o harness Codex, depois o que mexe no modelo de domínio.

## 1. Fila atual (ordem do owner, 2026-12-31: issues dos últimos 10 dias; uma minor por item)

- [ ] #763 "Neste computador": Codex e Claude Code no Windows, e conferir num Mac real (Linux, macOS e OpenCode no Windows entregues)
- [ ] #786 Gerenciador de arquivos: reabrir onde parou e ações à vista primeiro; criar, renomear, apagar e enviar depois
- [ ] #765 Instalar os agentes pelo app: falta atualizações, outros agentes, macOS, Windows e SSH (Linux x64 conferido)
- [ ] #776 OpenCode deste computador (Linux e macOS): conferir o dono da porta antes de enviar a senha
- [ ] #788 Web: outros dados que uma aba grava por cima da outra (projetos e conversas fixadas, "Perguntar", modelos favoritos); rascunhos já entregues
- [ ] #752 F-Droid: build livre sem ML Kit, Play Services, Parakeet e atualizador (perdas aceitas pelo owner em 2026-12-31)
- [ ] #780 Windows: quedas no driver de vídeo da Intel e na engine do Flutter (runtime do Visual C++ entregue na v2.135.0; espera um dump do `neo`)
- [ ] #789 Usar o CodeWalk só com um celular Android: OpenCode no próprio aparelho; primeiro o teste do owner no Termux, depois o guia dentro do app

## 2. Limpeza logo após o lote 1


## 3. UI/UX — restante

- [ ] #448 Data saver no celular
- [ ] #444 Aviso quando o navegador não abre o link de atualização

## 4. Robustez da sessão

- [ ] #413 Re-hidratação ao vivo mescla página disjunta atrás das linhas residentes
- [ ] #414 Bloco do topo da timeline desloca as linhas
- [ ] #415 Teste do caminho de erro na leitura de histórico antigo
- [ ] #421 Reler atividade da sessão ao mudar o filtro
- [ ] #429 Segurar replays durante troca de modelo ou agente
- [ ] #428 Política única para IDs de seleção
- [ ] #434 Acordar streams em toda troca de rede
- [ ] #419 Apagar rascunhos de sessões e servidores removidos
- [ ] #420 Limitar armazenamento de rascunhos órfãos
- [ ] #293 Teste de corrida na troca de modelo durante o envio
- [ ] #425 Capturar troca real de modelo e agente no OpenCode 2.0.22
- [ ] #443 Atualizar o rodapé de fundação do `BEHAVIOR.md`
- [ ] #479 Sessões dos projetos abertos pela leitura global do servidor

## 5. Codex: gates G1, G2 e G5

- [ ] #246 Gravações do Claude Code (G1)
- [ ] #260 Validar o modelo canônico contra as gravações (#257)
- [ ] #266 Teste de dois adaptadores (G2)
- [ ] #265 Schema final do CHP (G5)
- [ ] #399 Versionar ou descartar a evidência de contrato solta
- [ ] #237 ADR-059: modos de permissão
- [ ] #238 ADR-060: transição v1 → v2

## 6. Funcionalidades que mexem no modelo

- [ ] #288 Arquivos (#289 leitura, #290 edição)
- [ ] #286 Subagentes e bandeja de trabalho em segundo plano
- [ ] #287 Revert, fork e diff
- [ ] #483 Repensar a triagem de sessões: arquivar, lido/não lido, ocultar e inbox (OpenCode 2.2.7)
- [ ] #307 Voz: STT e leitura em voz alta
- [ ] #308 Exportar sessão e mensagem, encaminhar
- [ ] #309 Notificações e atenção, com sons
- [ ] #310 Instalação gerenciada do OpenCode
- [ ] #316 Cloudflare Access
- [ ] #317 Tailscale embutido
- [ ] #295 Servidor falso do OpenCode e checagem de drift (#297)
- [ ] #268 Pacote de transporte (#270, #271)

## 7. Saúde de engenharia

- [ ] #456 Timeout do `make check` em ARM64
- [ ] #461 Teste de arquivo temporário com `.tmp` no caminho
- [ ] #459 macOS: alvo mínimo em conflito com o Flutter 3.47.9
- [ ] #457 Guarda de arquitetura com prefixo de import
- [ ] #445 `cut_beta`: recusar sem `.task-memory`
- [ ] #477 Piso de cobertura dos pacotes
- [ ] #433 Dividir os maiores arquivos da v2
- [ ] #411 Suíte golden do xterm vendorizado
- [ ] #410 Artefato novo do Task Memory escondido do `git add`
- [ ] #478 Restos nativos da v1 no Windows, macOS e FileProvider do Android

## 8. Plataformas e GA

- [ ] #252 Esqueleto do workspace, fechamento (#255)
- [ ] #248 iOS
- [ ] #249 macOS
- [ ] #250 Monitor Android em segundo plano
- [ ] #251 Ciclo do OpenCode gerenciado por sistema
- [ ] #313 Builds de plataforma no CI
- [ ] #312 Atualizador e tooling, fechamento
- [ ] #228 Transição v1: instaladores (#230, #231)
- [ ] #439 `make release` da v1 para o v1.266.0 final
- [ ] #435 Gate do CodeWalk 2 escondido por checagem silenciosa (v1)
- [ ] #437 Atualização desktop relata sucesso após falha (v1)
- [ ] #442 Explicar a troca para a v2 ao lado de uma v1 no Linux
- [ ] #232 Release v1.266.0
- [ ] #314 Acessibilidade e localização
- [ ] #315 Medição de performance e bateria
- [ ] #226 Conexão por WireGuard (relato de usuário)
- [ ] #181 Telemetria não invasiva
- [ ] #318 Documentação da v2.0
- [ ] #319 Cutover
- [ ] #320 Release 2.0.0

## 9. Depois da v2.0

- **v2.1:** #322, #323, #324, #325, #326, #327, #328, #329, #330, #331, #332, #333, #334, #335
- **v2.2:** #336, #337, #338, #339, #340
- **v2.3:** #341, #342, #343, #344
- **Backlog:** #345, #346, #347, #348, #349, #350, #351, #352, #353, #354

## Não voltam (decisão do owner ou limite da API)

- Paridade visual por pixel com a v1 (2026-11-05).
- Editor dos padrões do OpenCode, rótulos de origem e card de permissões: o OpenCode 2 não grava config (#450).
- Busca de símbolos no `@`: o OpenCode 2 removeu `GET /find/symbol`.
- Share/copy link e "view tasks": sem rota no 2.0.22.
- Três linhas do painel lateral: Atualizar + Configurações e "Conectar a um servidor em execução" (as três funções seguem na toolbar) e o rótulo "Projetos abertos".
- Rótulos relativos de data nas mensagens ("há 5 min", "ontem"), trocados pela hora.
- Estilo clássico/refinado.
- Cores de abas por projeto (#451); os ícones de projeto ficam (2026-12-17).
- Diagnósticos com tags e performance nos logs do app (#449, 2026-12-17).
- Títulos gerados pelo cliente: vêm do servidor.
- Importação de dados da v1.
- Motores de voz Moonshine, Nemotron e Edge experimental, salvo pedido do owner.
- Mecânicas só da v1 (SWR, IDs otimistas, reconciliação, os 25 workarounds).

## Índice de consulta

- **#446** é o ledger das 285 seções da v1: serve de índice para achar a UX de referência no branch `v1`. Não é tarefa.
