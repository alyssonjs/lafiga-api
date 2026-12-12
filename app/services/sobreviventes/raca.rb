# frozen_string_literal: true

module Sobreviventes
  # A RAÇA na sobrevivência (L1.10, DD-06): o catálogo de Lafiga inteiro (`config/race_rules.yml`, com o overlay do
  # mestre, via `RaceRules`), mas só com os traços que a sobrevivência lê: o deslocamento, a visão no escuro e as
  # resistências a dano. O resto (o sopro, as magias inatas, as proficiências) fica para a progressão.
  #
  # Sem bônus racial de atributo (DD-52): os 6 valores são a matriz padrão como o jogador a pôs.
  module Raca
    module_function

    # As raças e sub-raças que a tela de criação oferece, com os traços já calculados.
    def catalogo
      RaceRules.rules.map do |chave, raca|
        subs = (raca[:subraces] || {}).map do |sk, sub|
          { id: sk.to_s, nome: sub[:name].to_s, tracos: tracos(raca: chave.to_s, sub_raca: sk.to_s) }
        end
        {
          id: chave.to_s, nome: raca[:name].to_s, exige_sub_raca: subs.any?,
          tracos: subs.any? ? nil : tracos(raca: chave.to_s, sub_raca: nil), sub_racas: subs,
        }
      end
    end

    # `{ 'deslocamento_ft' => 30, 'visao_no_escuro_ft' => 60, 'resistencias' => ['frio'] }`.
    # Erro (`ArgumentError`) quando a raça não existe, a sub-raça falta ou não é dela.
    def tracos(raca:, sub_raca:)
      base = RaceRules.find(raca)
      raise ArgumentError, "raça desconhecida: #{raca}" unless base

      subs = base[:subraces] || {}
      if subs.any?
        raise ArgumentError, "a raça #{raca} pede a sub-raça" if sub_raca.blank?
        raise ArgumentError, "sub-raça desconhecida: #{sub_raca}" unless subs[sub_raca.to_sym] || subs[sub_raca.to_s]
      elsif sub_raca.present?
        raise ArgumentError, "a raça #{raca} não tem sub-raças"
      end

      aplicada = RaceRules.apply(race_id: raca, subrace_id: sub_raca.presence, choices: {})
      {
        'deslocamento_ft' => aplicada[:speed].to_i,
        'visao_no_escuro_ft' => aplicada[:darkvision].to_i,
        'resistencias' => resistencias(aplicada[:traits]),
      }
    end

    # As resistências a dano dos `grants.defenses.resistance` dos traços (o mesmo caminho do `RaceProducer`), com o
    # `<damage>` da ancestralidade trocado pelo campo do traço; em minúsculas, sem repetir.
    def resistencias(traits)
      definicoes = RaceRules.trait_definitions || {}
      Array(traits).flat_map do |ref|
        ref = ref.is_a?(Hash) ? ref.symbolize_keys : { key: ref.to_s }
        definicao = definicoes[ref[:key].to_s.to_sym] || definicoes[ref[:key].to_s]
        defesas = definicao.is_a?(Hash) ? definicao.dig(:grants, :defenses) : nil
        next [] unless defesas.is_a?(Hash)

        Array(defesas[:resistance]).map do |tipo|
          tipo.to_s.gsub(/<([^<>\s]+)>/) { ref[Regexp.last_match(1).to_sym].to_s }.strip.downcase
        end
      end.reject(&:empty?).uniq.sort
    end
  end
end
