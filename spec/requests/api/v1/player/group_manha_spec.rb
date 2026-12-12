# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'A manhã da vila', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  it 'abre às 6h após a virada que contou o sobrevivente e fecha depois do visto' do
    inicio = Time.utc(2026, 10, 19, 12)
    travel_to(inicio) do
      dono = create(:user)
      jogador = create(:user)
      group = create(:group, dm_user: dono)
      create(:character, group: group, user: jogador)
      mundo = create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 1800, fator: 40)
      vila = create(:vila, group: group)
      create(:vila_participante, vila: vila, user: jogador)
      s = create(:sobrevivente, vila: vila, user: jogador, molhado_ate: 1200)
      Mundo::Evento.create!(mundo: mundo, chave: Mundo::Agenda::ViradaDoDia.chave(vila.id, 1),
                           tipo: 'virada_do_dia', minuto: 1680, dados: { 'vila_id' => vila.id },
                           processado_em: inicio, resultado: { 'sobreviventes' => {
                             s.id.to_s => { 'cobra' => true, 'primeira' => true, 'exaustao_antes' => 0,
                                            'exaustao' => 0, 'passos' => [], 'descansou' => false }
                           } })
      base = "/api/v1/player/groups/#{group.id}/vila/manha"
      get base, headers: bearer_headers_for(jogador), as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['manha']).to include('dia' => 1, 'primeira_noite' => true, 'abre' => true,
                                                         'molhou' => true)
      post "#{base}/vista", params: { dia: 1 }, headers: bearer_headers_for(jogador), as: :json
      expect(response).to have_http_status(:ok)
      get base, headers: bearer_headers_for(jogador), as: :json
      expect(response.parsed_body['manha']).to include('vista' => true, 'abre' => false)
    end
  end
end
