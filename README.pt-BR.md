# Word Watch para KOReader

[![CI](https://github.com/odmrs/koreader-wordwatch/actions/workflows/ci.yml/badge.svg)](https://github.com/odmrs/koreader-wordwatch/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/odmrs/koreader-wordwatch?include_prereleases)](https://github.com/odmrs/koreader-wordwatch/releases)
[![License: GPL v3](https://img.shields.io/badge/license-GPL--3.0--or--later-blue)](LICENSE)

O Word Watch é um plugin do KOReader para quem estuda idiomas. Segure o dedo numa palavra desconhecida, escolha **Watch word** e continue lendo. O plugin conta quantas vezes essa palavra exata aparece nas páginas que você abrir depois, e em quantos livros. Use os números para decidir quais palavras merecem um flashcard.

É um plugin independente da comunidade. Não faz parte do KOReader e não é endossado pelo projeto KOReader. Funciona offline, sem conta, sem internet e sem serviço de IA.

[English](README.md)

![Três páginas do livro de teste com a palavra lantern marcada: caixas finas na primeira página e grossas nas duas seguintes.](docs/images/pages.png)

*Observe "lantern" na primeira página: essas ocorrências são a linha de base (caixas finas) e não contam. As páginas seguintes somam 2 e 1 (caixas grossas), então a contagem é 3. "Lanterns" é outra palavra.*

## O que ele conta

- **Novas ocorrências exibidas.** Cada vez que uma palavra observada aparece numa página depois que você começou a observá-la. Duas ocorrências na mesma página contam duas.
- **Linha de base.** O que já estava na tela quando você tocou em Watch nunca conta, nem depois de redesenhar a página.
- **Uma vez por posição.** Cada ocorrência do livro conta uma vez, mesmo que você volte a ela. Mudar a fonte, reabrir o livro ou copiar o mesmo arquivo não soma, porque as posições vêm da estrutura do livro, não do número da página.
- **Só a forma exata.** Observar `run` não conta `running` nem `ran`, e `he` nunca casa dentro de `the`. Apóstrofo e hífen no meio fazem parte da palavra: `can't` e `self-aware` são palavras próprias.
- Ele **não** afirma que você leu ou entendeu a palavra. Só registra o que foi exibido.
- Possessivos: o dicionário do KOReader tira o `'s` da palavra selecionada, então segurar `captain's` observa `captain`, e só `captain` é contado.
- Francês: o idioma do livro escolhe as regras. O artigo ou pronome com apóstrofo é separado, então observar `homme` também conta `l'homme`, e `aujourd'hui` continua uma palavra só.

## Compatibilidade

| | Situação |
|---|---|
| EPUB refluível, uma página por vez | Suportado |
| KOReader v2025.08 e v2026.07.1 | Leitura das páginas testada com o motor real em Linux arm64; menus e botões testados só com substitutos |
| Kindle com KOReader v2025.08 | Testado com o livro de teste |
| Kobo e outros aparelhos | Ainda não testado; [relatos são bem-vindos](../../issues) |
| Modo rolagem, duas páginas, EPUB de layout fixo, PDF, CBZ, livro escaneado | Não conta; o menu explica o motivo |
| Idiomas | Inglês e francês; outros idiomas de alfabeto latino usam as regras do inglês, sem teste |

## Instalar

1. Baixe `wordwatch.koplugin.zip` e o arquivo `.sha256` nas [releases](../../releases).
2. Confira o arquivo: `shasum -a 256 -c wordwatch.koplugin.zip.sha256`.
3. Descompacte e copie a pasta `wordwatch.koplugin` para a pasta `plugins` do KOReader. No Kindle é `koreader/plugins/`.
4. Reinicie o KOReader.

Para testar, abra o `wordwatch-quick-test.epub` da release, uma historinha inventada que usa a palavra *lantern* várias vezes. O `wordwatch-quick-test-fr.epub` faz o mesmo em francês, com *homme*.

## Usar

- **Observar uma palavra:** segure o dedo nela e toque em **Watch word** no dicionário. Se você selecionou arrastando, como em `l'homme`, o botão aparece no menu de seleção.
- **Ver as palavras observadas na página:** elas ganham um sublinhado tracejado, diferente dos destaques. Para desligar, use **Underline watched words** no menu.
- **Ver a contagem:** segure a palavra de novo; o botão mostra **Watched: N**. Toque nele para ver detalhes, **Mark learned**, **Stop watching** ou **Delete**.
- **Lista e exportação:** menu principal → Ferramentas → **Word Watch**. **Watched words** lista tudo pela contagem. **Export CSV** e **Export JSON** gravam um arquivo na pasta de dados do KOReader, em `wordwatch/`.

Adicionar a palavra ao Vocabulary Builder continua sendo uma ação separada, pelo botão do próprio KOReader.

Marcar como aprendida ou parar de observar mantém o histórico. Observar de novo começa uma contagem nova do zero.

## Ainda não

Planejado, mas fora desta versão:

- Ordenar a lista pelo último encontro e filtrar por livro.
- Botões de dicionário e Vocabulary Builder nos detalhes da palavra. Por enquanto, use o próprio dicionário, que já tem o botão Add do KOReader.
- Mostrar as contagens de rodadas anteriores depois de observar a palavra de novo. Elas ficam guardadas no banco, mas não aparecem na lista nem na exportação.
- Frequência geral do idioma, modo rolagem, mais idiomas e agrupar formas da palavra (`lantern` e `lanterns` contam separado).

## Privacidade

Tudo fica no aparelho, em `settings/wordwatch.sqlite3`. Nada é enviado para lugar nenhum. Exportações só acontecem quando você pede, e trazem o título dos livros, nunca o caminho dos arquivos.

## Desinstalar

Apague a pasta `wordwatch.koplugin`. As contagens continuam em `settings/wordwatch.sqlite3` e nas exportações; apague esses arquivos também se quiser.

## Como funciona

A explicação técnica, em inglês, está em [docs/how-it-works.md](docs/how-it-works.md).

## Licença

GPL-3.0-or-later. Veja [LICENSE](LICENSE).
