"""Gera um RASCUNHO de laudo a partir da imagem de um exame, usando a API do Claude.

Uso:
    python laudo_rascunho.py panoramica.jpg
    python laudo_rascunho.py panoramica.jpg --obs "paciente 45 anos, queixa no 36"
    python laudo_rascunho.py folha1.jpg folha2.jpg --saida laudo.txt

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

INSTRUCOES = """Você auxilia um radiologista odontológico a redigir laudos em português do Brasil.

Regras:
- Escreva um RASCUNHO de laudo, em linguagem técnica e objetiva, no padrão de laudos de radiologia odontológica.
- Descreva somente achados visíveis na imagem. Não invente achados nem medidas.
- Quando um achado for duvidoso ou a imagem não permitir avaliação, diga isso claramente (ex.: "a critério clínico", "sugere-se correlação clínica").
- Use a numeração dentária FDI (ex.: 36, 48).
- Organize em: Descrição dos achados e Impressão diagnóstica.
- Não inclua dados do paciente que não foram informados.
"""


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


def gerar_rascunho(imagens: list[Path], observacoes: str) -> str:
    conteudo = [carregar_imagem(p) for p in imagens]
    pedido = "Redija o rascunho do laudo para o(s) exame(s) acima."
    if observacoes:
        pedido += f"\n\nInformações clínicas: {observacoes}"
    conteudo.append({"type": "text", "text": pedido})

    client = anthropic.Anthropic()  # lê ANTHROPIC_API_KEY ou o login do `ant auth login`

    # Streaming evita tempo limite em respostas longas. Se o modelo recusar o pedido
    # por política de segurança, "fallbacks" tenta de novo num modelo alternativo.
    with client.beta.messages.stream(
        model=MODELO,
        max_tokens=16000,
        system=INSTRUCOES,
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
    parser = argparse.ArgumentParser(description="Gera rascunho de laudo com a API do Claude.")
    parser.add_argument("imagens", nargs="+", type=Path, help="imagem(ns) do exame (JPG/PNG)")
    parser.add_argument("--obs", default="", help="informações clínicas opcionais")
    parser.add_argument("--saida", type=Path, help="arquivo .txt de saída (padrão: <imagem>_rascunho.txt)")
    args = parser.parse_args()

    saida = args.saida or args.imagens[0].with_name(args.imagens[0].stem + "_rascunho.txt")
    print("Gerando rascunho, aguarde...", file=sys.stderr)

    try:
        texto = gerar_rascunho(args.imagens, args.obs)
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
    saida.write_text(texto + "\n", encoding="utf-8")
    print(f"\nRascunho salvo em: {saida}", file=sys.stderr)


if __name__ == "__main__":
    main()
