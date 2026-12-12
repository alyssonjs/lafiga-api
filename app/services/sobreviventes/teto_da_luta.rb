# frozen_string_literal: true

module Sobreviventes
  # O TETO DA LUTA (doc 54 §11 B3): a luta por turnos roda no cliente, e o DevTools troca o que ele relata. O servidor não refaz a
  # luta (isso é outro plano); só recusa o impossível. Os números são generosos de propósito: o jogador honesto nunca bate neles.
  # - as rodadas não passam do tempo real: no máximo 1 por `SEGUNDOS_POR_RODADA` desde o começo, mais 1;
  # - o dano somado não passa de `DANO_POR_RODADA` × rodadas (o crítico da arma maior + a magia de área + o companheiro cabem).
  module TetoDaLuta
    module_function

    DANO_POR_RODADA = 60
    SEGUNDOS_POR_RODADA = 1

    # as rodadas que cabem no tempo entre `desde` e `agora`
    def rodadas_possiveis(desde, agora)
      [(agora.to_f - desde.to_f).floor / SEGUNDOS_POR_RODADA, 0].max + 1
    end

    def dano_possivel(rodadas)
      rodadas.to_i * DANO_POR_RODADA
    end
  end
end
