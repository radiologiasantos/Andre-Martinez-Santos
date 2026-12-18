"""Gera um RASCUNHO de laudo de panorâmica no padrão Santos, usando a API do Claude.

Uso:
    python laudo_rascunho.py panoramica.jpg
    python laudo_rascunho.py panoramica.jpg --nome "Maria Silva" --nascimento 12/03/1980 \
        --indicacao "Dr. Fulano" --data 18/12/2026 --pedido "Panorâmica" --obs "dor no 36"

As regras, a estrutura e o catálogo de frases ficam em instrucoes/panoramica/padrao_santos.md.
Edite esse arquivo para mudar o padrão; não é preciso mexer neste código.

Credencial (escolha uma, nunca coloque a chave dentro deste arquivo):
    - ant auth login                       (login pelo navegador, sem chave)
    - variável de ambiente ANTHROPIC_API_KEY=sk-ant-...

O texto gerado é apenas um rascunho e precisa ser revisado e assinado pelo radiologista.
"""

import argparse
import base64
import mimetypes
import sys
from pathlib import Path

import anthropic

MODELO = "claude-opus-5-5"
LIMITE_IMAGEM_MB = 5  # limite da API por imagem
TIPOS_ACEITOS = {"image/jpeg", "image/png", "image/webp", "image/gif"}

PASTA_PROJETO = Path(__file__).parent
ARQUIVO_INSTRUCOES = PASTA_PROJETO / "instrucoes" / "panoramica" / "padrao_santos.md"
PASTA_LAUDOS = PASTA_PROJETO / "laudos"


def carregar_imagem(caminho: Path) -> dict:
    if not caminho.is_file():
        sys.exit(f"Arquivo não encontrado: {caminho}")
    tipo, _ = mimetypes.guess_type(caminho.name)
    if tipo not in TIPOS_ACEITOS:
        sys.exit(f"Formato não suportado ({caminho.name}). Use JPG, PNG, WEBP ou GIF.")
    dados = caminho.read_bytes()
    if len(dados) > LIMITE_IMAGEM_MB * 1024 * 1024:
        sys.exit(f"{caminho.name} tem mais de {LIMITE_IMAGEM_MB} MB. Reduza a imagem e tente de novo.")
    return {
        "type": "image",
        "source": {
            "type": "base64",
            "media_type": tipo,
            "data": base64.standard_b64encode(dados).decode("utf-8"),
        },
    }


def gerar_rascunho(imagens: list[Path], cabecalho: dict[str, str], observacoes: str) -> str:
    if not ARQUIVO_INSTRUCOES.is_file():
        sys.exit(f"Arquivo de instruções não encontrado: {ARQUIVO_INSTRUCOES}")
    instrucoes = ARQUIVO_INSTRUCOES.read_text(encoding="utf-8")

    conteudo = [carregar_imagem(p) for p in imagens]
    linhas = [f"{campo}: {valor or '[preencher]'}" for campo, valor in cabecalho.items()]
    pedido = "Redija o rascunho do laudo da panorâmica acima.\n\nCabeçalho:\n" + "\n".join(linhas)
    if observacoes:
        pedido += f"\n\nInformações clínicas: {observacoes}"
    conteudo.append({"type": "text", "text": pedido})

    client = anthropic.Anthropic()  # lê ANTHROPIC_API_KEY ou o login do `ant auth login`

    # Streaming evita tempo limite em respostas longas. Se o modelo recusar o pedido
    # por política de segurança, "fallbacks" tenta de novo num modelo alternativo.
    with client.beta.messages.stream(
        model=MODELO,
        max_tokens=16000,
        # As instruções são iguais em todo exame: o cache barateia as chamadas seguidas.
        system=[{"type": "text", "text": instrucoes, "cache_control": {"type": "ephemeral"}}],
        output_config={"effort": "high"},
        betas=["server-side-fallback-2026-07-01"],
        fallbacks="default",
        messages=[{"role": "user", "content": conteudo}],
    ) as stream:
        resposta = stream.get_final_message()

    if resposta.stop_reason == "refusal":
        motivo = resposta.stop_details.explanation if resposta.stop_details else ""
        sys.exit(f"O modelo recusou o pedido. {motivo}".strip())

    # Se houve troca de modelo, usa só o texto produzido depois da última troca.
    blocos = resposta.content
    ultima_troca = max((i for i, b in enumerate(blocos) if b.type == "fallback"), default=-1)
    texto = "".join(b.text for b in blocos[ultima_troca + 1 :] if b.type == "text").strip()

    if resposta.stop_reason == "max_tokens":
        texto += "\n\n[Aviso: o texto foi cortado por atingir o limite de tamanho.]"
    return texto


def main() -> None:
    parser = argparse.ArgumentParser(description="Gera rascunho de laudo de panorâmica (padrão Santos).")
    parser.add_argument("imagens", nargs="+", type=Path, help="imagem(ns) da panorâmica (JPG/PNG)")
    parser.add_argument("--nome", default="", help="nome do paciente")
    parser.add_argument("--nascimento", default="", help="data de nascimento")
    parser.add_argument("--indicacao", default="", help="profissional que indicou")
    parser.add_argument("--data", default="", help="data do atendimento")
    parser.add_argument("--pedido", default="", help="pedido do exame")
    parser.add_argument("--obs", default="", help="informações clínicas opcionais")
    parser.add_argument("--saida", type=Path, help="arquivo .txt de saída (padrão: laudos/<imagem>_rascunho.txt)")
    args = parser.parse_args()

    saida = args.saida or PASTA_LAUDOS / (args.imagens[0].stem + "_rascunho.txt")
    print("Gerando rascunho, aguarde...", file=sys.stderr)

    try:
        cabecalho = {
            "Nome": args.nome,
            "Data de nascimento": args.nascimento,
            "Indicação": args.indicacao,
            "Data do atendimento": args.data,
            "Pedido do exame": args.pedido,
        }
        texto = gerar_rascunho(args.imagens, cabecalho, args.obs)
    except TypeError as e:
        # O SDK levanta TypeError quando não encontra nenhuma credencial.
        if "authentication" not in str(e):
            raise
        sys.exit("Nenhuma credencial encontrada. Rode `ant auth login` ou defina ANTHROPIC_API_KEY.")
    except anthropic.AuthenticationError:
        sys.exit("Credencial inválida ou ausente. Rode `ant auth login` ou defina ANTHROPIC_API_KEY.")
    except anthropic.PermissionDeniedError:
        sys.exit("A chave não tem permissão para este modelo.")
    except anthropic.RateLimitError:
        sys.exit("Limite de uso atingido. Tente de novo em alguns minutos.")
    except anthropic.BadRequestError as e:
        sys.exit(f"Pedido inválido: {e.message}")
    except anthropic.APIStatusError as e:
        sys.exit(f"Erro da API ({e.status_code}): {e.message}")
    except anthropic.APIConnectionError:
        sys.exit("Sem conexão com a API. Verifique a internet.")

    print(texto)
    saida.parent.mkdir(parents=True, exist_ok=True)
    saida.write_text(texto + "\n", encoding="utf-8")
    print(f"\nRascunho salvo em: {saida}", file=sys.stderr)


if __name__ == "__main__":
    main()
