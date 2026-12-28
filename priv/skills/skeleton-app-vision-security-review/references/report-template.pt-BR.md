[English](report-template.md) | [Português (Brasil)](report-template.pt-BR.md)

# Modelo de relatório

No idioma de quem pediu, direto, para uma equipe de desenvolvimento e segurança. Sem enfeite.

```
# Revisão de segurança: <escopo> · <data>

## Resumo
- Aplicações analisadas: N (M com inventário recente)
- Achados abertos: X (críticos: a · altos: b · médios: c · baixos: d)
- Resolvidos desde o último relatório: Y
- Atenção: <aplicações com last_seen_at antigo ou sem inventário>

## O que mudou desde o último relatório
- <pacote> em <aplicação>: <versão antiga> → <versão atual> (resolvido)
(Use `resolved_since_last_report`. Se não houve mudança, diga isso.)

## Ações recomendadas (em ordem de prioridade)
1. <aplicação> · <severidade> · <CVE>
   O quê: <pacote> <versão> → <fixed_in>. <por que importa, em uma frase>
   Como: `<comando>` (atualize a dependência direta <nome>, que traz <pacote transitivo>)
   Risco da atualização: <salto de major? mudança de API?>
   Alcançabilidade: <reachable | unreachable | não verificada> · Fonte: <link>

## Achados abertos
| Aplicação | Pacote | Versão | Severidade | CVE | Corrigido em | Alcançável |
|---|---|---|---|---|---|---|

## Descartados
- <pacote> em <aplicação>: <motivo do descarte> (por <agente>)

## Limitações
- Fontes consultadas: <lista>
- Inventário mostra o que estava rodando quando a aplicação subiu (última leitura: <data>).
- Alcançabilidade não verificada para: <lista>
```

Regras: ordene as ações por severidade e alcançabilidade; agrupe a mesma correção que vale para várias
aplicações; nunca omita as limitações.
