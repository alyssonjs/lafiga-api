# frozen_string_literal: true

require 'rails_helper'

# A EDIÇÃO do sobrevivente (`06-edicao-do-personagem.md`): a aparência e os traços livres; o nome uma vez nos 7 dias.
RSpec.describe 'PATCH vila/sobrevivente (a edição)', type: :request do
  let(:dono)    { create(:user) }
  let(:jogador) { create(:user) }
  let(:group)   { create(:group, dm_user: dono) }
  let!(:pc)     { create(:character, user: jogador, group: group) }
  let(:base)    { "/api/v1/player/groups/#{group.id}/vila" }
  let(:ficha) do
    {
      nome: 'Brena', raca: 'dwarf', sub_raca: 'hill',
      atributos: { str: 14, dex: 12, con: 15, int: 8, wis: 13, cha: 10 },
      pericias: %w[survival medicine], aparencia: { corpo: 'feminino' },
      antecedente: 'sage', bonus: { modo: '2-1', atributos: %w[int wis] },
    }
  end

  def pede(verbo, caminho, user, corpo = nil)
    send(verbo, caminho, params: corpo, headers: bearer_headers_for(user), as: :json)
    response.parsed_body
  end

  before do
    pede(:post, "#{base}/entrar", jogador)
    pede(:post, "#{base}/sobrevivente", jogador, sobrevivente: ficha)
  end

  it 'muda a aparência, os traços e o nome (uma vez); a raça não muda' do
    corpo = pede(:patch, "#{base}/sobrevivente", jogador, sobrevivente: {
      nome: 'Brenna', aparencia: { corpo: 'feminino', cabelo: 'coque' }, tracos: { ideal: 'A vida.' }, raca: 'elf',
    })
    expect(response).to have_http_status(:ok)
    expect(corpo['sobrevivente']).to include('nome' => 'Brenna', 'raca' => 'dwarf', 'nome_ja_mudou' => true,
                                             'tracos_pessoais' => { 'ideal' => 'A vida.' })
    expect(corpo['sobrevivente']['aparencia']).to include('cabelo' => 'coque')

    corpo = pede(:patch, "#{base}/sobrevivente", jogador, sobrevivente: { nome: 'Bruna' })
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors'].join).to include('já mudou')
  end

  it 'depois dos 7 dias o nome não muda; a aparência sim' do
    Sobrevivente.find_by(user_id: jogador.id).update_columns(created_at: 8.days.ago)
    pede(:patch, "#{base}/sobrevivente", jogador, sobrevivente: { nome: 'Bruna' })
    expect(response).to have_http_status(:unprocessable_entity)

    pede(:patch, "#{base}/sobrevivente", jogador, sobrevivente: { aparencia: { corpo: 'masculino' } })
    expect(response).to have_http_status(:ok)
  end

  it 'sem sobrevivente é 422; sem token, 401' do
    pede(:post, "#{base}/entrar", dono)
    pede(:patch, "#{base}/sobrevivente", dono, sobrevivente: { nome: 'X' })
    expect(response).to have_http_status(:unprocessable_entity)

    patch "#{base}/sobrevivente", params: { sobrevivente: { nome: 'X' } }, as: :json
    expect(response).to have_http_status(:unauthorized)
  end
end
