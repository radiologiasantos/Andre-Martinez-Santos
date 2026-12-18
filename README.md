# Andre-Martinez-Santos

## Rascunho de laudo com a API do Claude

`laudo_rascunho.py` envia a imagem de uma panorâmica para a API do Claude e salva um **rascunho** de laudo no padrão Santos em `.txt`. O rascunho sempre precisa ser revisado pelo radiologista: os itens duvidosos vêm marcados com `[CONFIRMAR]`.

As regras, a estrutura do laudo e o catálogo de frases ficam em [`instrucoes/panoramica_santos.md`](instrucoes/panoramica_santos.md). Para mudar uma frase ou acrescentar outra, edite esse arquivo; não é preciso mexer no código.

### Instalar

```bash
pip install -r requirements.txt
```

### Credencial (escolha uma)

Login pelo navegador, sem chave:

```bash
ant auth login
```

Ou a chave do Claude Console (platform.claude.com → API Keys) numa variável de ambiente. Nunca coloque a chave no código nem a envie ao GitHub.

```bash
export ANTHROPIC_API_KEY="sk-ant-..."
```

### Usar

```bash
python laudo_rascunho.py panoramica.jpg
python laudo_rascunho.py panoramica.jpg --nome "Maria Silva" --nascimento 12/03/1980 --indicacao "Dr. Fulano" --data 18/12/2026 --pedido "Panorâmica" --obs "dor no 36"
python laudo_rascunho.py panoramica.jpg --saida laudo.txt
```

Os campos do cabeçalho que não forem informados saem como `[preencher]`.

Imagens aceitas: JPG, PNG, WEBP ou GIF, até 5 MB cada.
