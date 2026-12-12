# frozen_string_literal: true

module Sobreviventes
  # O teste de d20 dos ofícios da carcaça e do varal (doc 52 C4): carnear, esfolar, tirar o veneno, curtir, defumar. Só rola e
  # descreve o dado (HMAC, idempotente pela `chave`); a regra de cada ofício (qual atributo, CD, vantagem) é de quem chama.
  module TesteDeOficio
    module_function

    # a ferramenta do PHB que o sobrevivente aprendeu ("Ferramentas de curtidor"), sem diferenciar caixa nem acento solto
    def tem_ferramenta?(sobrevivente, nome)
      alvo = normaliza(nome)
      Array(sobrevivente.ferramentas).any? { |f| normaliza(f) == alvo }
    end

    # → { dados: [14, 6] (o que rolou), natural:, modo:, bonus:, total:, cd:, atributo:, sucesso:, margem:, rolagem_id:, chave: }
    def rola(sobrevivente, chave:, contexto:, atributo:, cd:, proficiente:, vantagem: 'normal')
      r = Dados::Teste.call(
        chave: chave, atributo: sobrevivente.modificador(atributo), proficiencia: Sobrevivente::PROFICIENCIA,
        proficiente: proficiente, situacional: Necessidades.penalidade_d20(sobrevivente.exaustao), cd: cd,
        vantagem: vantagem, fonte: :hmac, contexto: contexto,
      )
      grupo = r.dados.first
      { dados: grupo.fetch('rolagens'), natural: r.detalhe['natural'], modo: vantagem,
        bonus: r.total - grupo.fetch('mantidos').sum, total: r.total, cd: cd, atributo: atributo.to_s,
        sucesso: r.detalhe['sucesso'], margem: r.detalhe['margem'], rolagem_id: r.id, chave: r.chave }
    end

    # os 5 graus do teste (GDD rolagens-e-trabalho §4; `mult_sucesso` de trabalhadores-e-oficinas §5): falha por 5 ou mais
    # ×0,25, falha ×0,5, sucesso ×1, +5 bom ×1,25, +10 excelente ×1,5 → [grau, multiplicador]
    def grau(margem)
      if margem <= -5 then ['falha_grave', 0.25]
      elsif margem.negative? then ['falha', 0.5]
      elsif margem >= 10 then ['excelente', 1.5]
      elsif margem >= 5 then ['bom', 1.25]
      else ['sucesso', 1.0]
      end
    end

    def normaliza(texto)
      texto.to_s.unicode_normalize(:nfd).gsub(/\p{Mn}/, '').downcase.strip
    end
  end
end
