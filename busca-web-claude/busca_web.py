"""Faz uma pergunta ao Claude com busca na web e mostra a resposta com as fontes."""

import anthropic

client = anthropic.Anthropic()
messages = [{"role": "user", "content": "Quais são as últimas notícias sobre o rover em Marte?"}]
extra = {}
partes, fontes = [], {}

for _ in range(6):  # primeira chamada + até 5 retomadas
    response = client.beta.messages.create(
        model="claude-opus-5-6",
        max_tokens=16000,
        output_config={"effort": "medium"},
        tools=[{"type": "web_search_20260318", "name": "web_search", "max_uses": 5}],
        # Se o modelo recusar a pergunta, tenta outro modelo automaticamente
        betas=["server-side-fallback-2026-07-01"],
        fallbacks="default",
        messages=messages,
        **extra,
    )

    for block in response.content:
        if block.type == "text":
            partes.append(block.text)
            for c in block.citations or []:
                if c.type == "web_search_result_location":
                    fontes[c.url] = c.title or c.url
        elif block.type == "web_search_tool_result" and not isinstance(block.content, list):
            print(f"Erro na busca: {block.content.error_code}")

    if response.stop_reason != "pause_turn":
        break
    # Retomada: devolve a resposta sem alterações, sem mensagem de "continue"
    messages.append({"role": "assistant", "content": response.content})
    if response.container:
        extra["container"] = response.container.id

if response.stop_reason != "end_turn":
    print(f"Aviso: resposta incompleta (stop_reason={response.stop_reason})")

print("".join(partes))
if fontes:
    print("\nFontes:")
for url, titulo in fontes.items():
    print(f"- {titulo}: {url}")
