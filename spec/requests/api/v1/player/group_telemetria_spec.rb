# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'A telemetria da vila', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 19, 12) }
  let(:dono) { create(:user) }
  let(:jogador) { create(:user) }
  let(:group) { create(:group, dm_user: dono) }
  let(:base) { "/api/v1/player/groups/#{group.id}/vila/telemetria" }

  def envia(lista)
    post base, params: { eventos: lista }, headers: bearer_headers_for(jogador), as: :json
    response.parsed_body
  end

  it 'grava o lote com o tempo real desde a chegada e a contagem online' do
    travel_to(inicio) do
      create(:character, group: group, user: jogador)
      create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40)
      vila = create(:vila, group: group)
      create(:vila_participante, vila: vila, user: jogador)
      s = create(:sobrevivente, vila: vila, user: jogador, batimento_em: inicio,
                tutorial: { 'chegada_ms' => Mundo::Relogio.ms(inicio), 'modo' => 'curto' })
      travel_to(inicio + 10.seconds) # sem bloco: o de fora já congela o relógio
      corpo = envia([{ evento: 'tut_passo_abriu', passo: 'P00-vau', minuto: 720, dados: {} },
                     { evento: 'tut_dica', passo: 'P00-vau', minuto: 720, dados: { nivel: 1 } }])
      expect(response).to have_http_status(:ok)
      expect(corpo).to eq('gravados' => 2)
      expect(VilaTelemetria.where(sobrevivente: s).pluck(:t_real_s, :online, :modo)).to eq([[10, 1, 'curto']] * 2)
    end
  end

  it 'recusa o lote inteiro se houver evento fora da lista ou reservado ao servidor' do
    travel_to(inicio) do
      create(:character, group: group, user: jogador)
      create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40)
      vila = create(:vila, group: group)
      create(:vila_participante, vila: vila, user: jogador)
      create(:sobrevivente, vila: vila, user: jogador)
      bom = { evento: 'tut_passo_abriu', passo: 'P00-vau', minuto: 720, dados: {} }
      expect(envia([bom, { evento: 'inventado', minuto: 720 }])['errors']).to include('lista')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(envia([bom, { evento: 'tut_gelada', minuto: 720 }])['errors']).to include('servidor')
      expect(envia([bom, { evento: 'tut_falha', minuto: 720, dados: { causa: 'sede' } }])['errors']).to include('servidor')
      expect(VilaTelemetria.count).to eq(0)
    end
  end
end
