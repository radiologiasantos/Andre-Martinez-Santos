# Instruções por tipo de exame

Cada pasta guarda as regras, a estrutura do laudo e o catálogo de frases de um tipo de exame, no padrão Santos. O script lê esses arquivos e os envia ao Claude.

| Pasta | Exame | Situação |
|---|---|---|
| `panoramica/` | Radiografia panorâmica | Em uso (`padrao_santos.md`) |
| `tcfc/` | Tomografia computadorizada de feixe cônico | A preencher |
| `endodontia/` | TCFC de FOV reduzido para canais | A preencher |
| `implante/` | Planejamento de implante (TCFC) | A preencher |
| `dente_incluso/` | Dentes inclusos (TCFC) | A preencher |

Para mudar uma frase, edite o arquivo da pasta; não é preciso mexer no código.
