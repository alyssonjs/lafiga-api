# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'A volta à vila', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  it 'o batimento que volta grava a ausência e o fogo apagado aparece como fato' do
    inicio = Time.utc(2026, 10, 19, 12)
    travel_to(inicio) do
      dono = create(:user)
      jogador = create(:user)
      group = create(:group, dm_user: dono)
      create(:character, group: group, user: jogador)
      mundo = create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40)
      vila = create(:vila, group: group)
      create(:vila_participante, vila: vila, user: jogador)
      s = create(:sobrevivente, vila: vila, user: jogador)
      mapa = create(:battle_map, :vila, group: group)
      base = "/api/v1/player/groups/#{group.id}/vila"
      post "#{base}/necessidades/batimento", headers: bearer_headers_for(jogador), as: :json
      expect(s.reload.ultima_ausencia).to be_nil

      travel_to(inicio + 3.minutes) # sem bloco: o de fora já congela o relógio
      Mundo::Evento.create!(mundo: mundo, chave: 'fogueira:ensaio', tipo: 'fogueira_apaga', minuto: 780,
                           dados: { 'battle_map_id' => mapa.id, 'objeto_id' => 'fogo-1' },
                           processado_em: Time.current, resultado: { 'fim' => 'apagou' })
      post "#{base}/necessidades/batimento", headers: bearer_headers_for(jogador), as: :json
      expect(response.parsed_body.dig('batimento', 'voltou')).to be(true)
      expect(s.reload.ultima_ausencia).to include('desde_ms' => Mundo::Relogio.ms(inicio),
                                                  'ate_ms' => Mundo::Relogio.ms(Time.current), 'vista' => false)
      get "#{base}/ausencia", headers: bearer_headers_for(jogador), as: :json
      expect(response.parsed_body.dig('ausencia', 'fatos')).to include(include('tipo' => 'fogo',
                                                                            'texto' => 'A fogueira apagou às 13h.'))
    end
  end
end
