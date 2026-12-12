# frozen_string_literal: true

module Sobreviventes
  # A ficha mínima dos bichos da vila. O estado e a posição ficam no bloco.
  module Caca
    module_function

    Recusa = Coleta::Recusa
    CONFIG = JSON.parse(File.read(Rails.root.join('config/mundo/caca.json'))).freeze
    ESPECIES = CONFIG.fetch('especies').freeze
    ANEL = CONFIG.fetch('anel').freeze
    JANELA_ATAQUE_S = CONFIG.fetch('janela_ataque_s')
    # (doc 52 C1) as horas de cada atividade ([de, até) em horas do mundo) e o fator do repovoar por estação (nil = não repovoa)
    HORAS = CONFIG.fetch('horas').freeze
    REPOVOA_POR_ESTACAO = CONFIG.fetch('repovoa_por_estacao').freeze
    TEMPERAMENTOS = %w[passivo neutro agressivo].freeze
    # o anel da entrada nasceu na v1 da ficha: a semente dele fica nela (o anel de um mapa novo sai como saía)
    ANEL_VERSAO = 1

    def especie(nome)
      ESPECIES.fetch(nome.to_s) { raise Recusa, 'espécie desconhecida' }
    end

    # o temperamento da ficha (o passivo foge; o neutro avisa e fica; o agressivo ataca)
    def temperamento(regra)
      regra.fetch('temperamento', 'passivo')
    end

    def distancia(a_col, a_lin, b_col, b_lin)
      [(a_col - b_col).abs, (a_lin - b_lin).abs].max
    end

    def janela(agora)
      (agora.to_f / JANELA_ATAQUE_S).floor
    end
  end
end
