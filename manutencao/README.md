# Manutenção segura dos PCs da clínica

Script em PowerShell que limpa arquivos temporários, caches e logs antigos dos computadores Windows da clínica e gera relatórios de cada PC.

**Por padrão ele só simula**: mostra o que seria apagado e quanto espaço seria liberado, sem apagar nada. Para limpar de verdade é preciso pedir explicitamente.

## O que o script NUNCA faz

- Não toca em pastas ou arquivos dos programas de imagem e laudo: **OnDemand3D, CBCTHub, Cfaz, iDoc / Studio 3, Radiomemory, Medit, exocad/DentalCAD, Blue Sky Plan, 3Shape, Nexo rad** e licenças Sentinel/HASP, nem em pastas com "DICOM", "Laudo", "Exame", "Paciente", "Tomografia", "Panorâmica" no caminho.
- Não apaga arquivos de imagem ou documento (`.dcm`, `.jpg`, `.png`, `.tif`, `.pdf`, `.docx`, `.xfm`, `.stl` …), mesmo que estejam numa pasta temporária.
- Não apaga nada que tenha sido modificado nos últimos 3 dias.
- Não segue atalhos de pasta (para não “escapar” para outras pastas).
- Se algum programa de imagem/laudo estiver **aberto com janela**, pula a limpeza das pastas temporárias (componentes em segundo plano, como o OD3DIMS do OnDemand3D, não bloqueiam, porque as pastas deles já estão protegidas).
- Não desinstala programas e não mexe na inicialização do Windows: isso só aparece nos relatórios, para você decidir.
- Não esvazia a Lixeira, a menos que você peça (pode haver um exame apagado por engano lá).

Para proteger mais alguma pasta, acrescente o nome na lista `$PalavrasProtegidas` no começo do `Manutencao-PC.ps1`.

## O que ele limpa

| Item | Regra |
|---|---|
| Temporários dos usuários e do Windows | arquivos com mais de 3 dias |
| Cache do Chrome, Edge, Brave e Firefox | só o cache (favoritos, senhas e histórico ficam) |
| Downloads antigos do Windows Update | mais de 10 dias (já instalados) |
| Logs antigos do Windows, despejos de memória (crash), relatórios de erro | mais de 30 dias |
| Cache da Otimização de Entrega do Windows | mais de 3 dias |
| Lixeira | só com `-EsvaziarLixeira` (o tamanho mostrado é a soma real dos arquivos, de todos os usuários) |
| Componentes antigos do Windows Update (DISM) | só com `-LimparComponentesWindows` |

Arquivos em uso são ignorados e ficam para a próxima vez.

## Como rodar (jeito fácil)

1. Copie a pasta `manutencao` para o PC (pen drive, rede ou baixando do GitHub).
2. Feche OnDemand3D, CBCTHub, Cfaz, iDoc e os navegadores.
3. Dê dois cliques em **`Simular.bat`**. O Windows vai pedir permissão de administrador: aceite.
4. Leia o resultado na tela. Nada foi apagado.
5. Se estiver tudo certo, dê dois cliques em **`Executar-Limpeza.bat`** e digite `SIM` quando ele pedir.

## Como rodar (PowerShell)

Abra o PowerShell **como administrador** na pasta `manutencao`:

```powershell
# Simulação (padrão, não apaga nada)
powershell -ExecutionPolicy Bypass -File .\Manutencao-PC.ps1

# Limpeza de verdade (pede para digitar SIM)
powershell -ExecutionPolicy Bypass -File .\Manutencao-PC.ps1 -Executar

# Limpeza completa, incluindo Lixeira e componentes do Windows Update
powershell -ExecutionPolicy Bypass -File .\Manutencao-PC.ps1 -Executar -EsvaziarLixeira -LimparComponentesWindows
```

Outras opções:

| Parâmetro | Para que serve |
|---|---|
| `-DiasTemporarios 7` | só apaga temporários com mais de 7 dias (padrão 3) |
| `-DiasLogs 60` | idade mínima de logs e relatórios de erro (padrão 30) |
| `-SemConfirmacao` | não pergunta SIM (para agendar no Agendador de Tarefas) |
| `-PastaRelatorios D:\Relatorios` | salva os relatórios em outra pasta |

Sem administrador o script também roda, mas limpa só o usuário atual.

## Relatórios gerados

A cada execução é criada a pasta `relatorios\<NOME-DO-PC>_<data-hora>` ao lado do script, com:

- `log.txt`: tudo o que foi feito (ou seria feito, na simulação).
- `arquivos-a-apagar.csv`: cada arquivo que seria apagado (ou foi), com tamanho e data. Confira antes de usar `-Executar`.
- `resumo-limpeza.csv`: quanto cada categoria ocupa e quanto foi liberado.
- `inicializacao.csv`: programas que abrem junto com o Windows. A coluna `Ativo` mostra se ainda estão ligados ou já foram desativados, e `Critico` marca os de imagem/laudo.
- `programas-instalados.csv`: todos os programas, com tamanho e data de instalação, para avaliar o que não é mais usado. A coluna `Critico` marca os de imagem/laudo, que não devem ser removidos.
- `resumo-pc.txt`: Windows, processador, memória, discos e há quantos dias o PC está ligado.

Os arquivos `.csv` abrem direto no Excel.

## Requisitos

Windows 10 ou 11 com o Windows PowerShell 5.1, que já vem instalado.
