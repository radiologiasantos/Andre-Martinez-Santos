# Andre-Martinez-Santos

## Rascunho de laudo com a API do Claude

`laudo_rascunho.py` envia a imagem de um exame para a API do Claude e salva um **rascunho** de laudo em `.txt`. O rascunho sempre precisa ser revisado pelo radiologista.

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
python laudo_rascunho.py panoramica.jpg --obs "paciente 45 anos, dor no 36"
python laudo_rascunho.py folha1.jpg folha2.jpg --saida laudo.txt
```

Imagens aceitas: JPG, PNG, WEBP ou GIF, até 5 MB cada.
