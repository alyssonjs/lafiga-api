# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Api::V1::AssistenteController', type: :request do
  let(:user) { create(:user) }
  let(:resposta_do_claude) do
    double(
      stop_reason: :end_turn,
      model: :'claude-sonnet-5-5',
      content: [double(type: :text, text: 'Sim: a vantagem anula a desvantagem.')],
      usage: double(input_tokens: 900, output_tokens: 40, cache_read_input_tokens: 0, cache_creation_input_tokens: 0)
    )
  end
  let(:client) { double(messages: double(create: resposta_do_claude)) }

  before { allow(Anthropic::Client).to receive(:new).and_return(client) }
  around do |exemplo|
    antes = ENV.to_h.slice('ANTHROPIC_API_KEY', 'ASSISTENTE_LIMITE_DIARIO')
    ENV['ANTHROPIC_API_KEY'] = 'chave-de-teste'
    ENV['ASSISTENTE_LIMITE_DIARIO'] = '2'
    exemplo.run
  ensure
    %w[ANTHROPIC_API_KEY ASSISTENTE_LIMITE_DIARIO].each { |k| antes.key?(k) ? ENV[k] = antes[k] : ENV.delete(k) }
  end

  it 'sem token: 401' do
    post '/api/v1/assistente', params: { pergunta: 'Vantagem e desvantagem se anulam?' }
    expect(response).to have_http_status(:unauthorized)
  end

  it 'logado: 201 com o texto, grava o uso e manda as regras da casa no prompt do sistema' do
    WikiArticle.create!(section: 'regras-da-casa', slug: 'r-99', position: 1,
                        data: { 'title' => 'Poções como Ação Bônus', 'summary' => 'Beber poção é ação bônus.' })

    expect do
      post '/api/v1/assistente', params: { pergunta: 'Vantagem e desvantagem se anulam?' }, headers: bearer_headers_for(user)
    end.to change(AssistenteUso, :count).by(1)

    expect(response).to have_http_status(:created)
    corpo = response.parsed_body['resposta']
    expect(corpo['texto']).to eq('Sim: a vantagem anula a desvantagem.')
    expect(corpo['restantes_hoje']).to eq(1)
    expect(AssistenteUso.last.input_tokens).to eq(900)
    expect(client.messages).to have_received(:create).with(hash_including(
      system_: [hash_including(text: include('ZARAGOD').and(include('Poções como Ação Bônus')),
                               cache_control: { type: 'ephemeral' }),
                hash_including(text: include('CONTEXTO DO USUÁRIO'), cache_control: { type: 'ephemeral' })]
    ))
  end

  it 'conversa: manda o histórico, a página e só as anotações que o usuário vê (nunca as do mestre)' do
    grupo = create(:group, name: 'Os Perdidos')
    create(:character, user: user, group: grupo, name: 'Stivi')
    outro = create(:user)
    CampaignNote.create!(group: grupo, user: outro, title: 'O dragão', body: 'Mora na torre.')
    CampaignNote.create!(group: grupo, user: outro, title: 'Segredo', body: 'O rei é o vilão.', visibility: :dm_only)

    post '/api/v1/assistente', params: {
      pagina: '/home',
      mensagens: [
        { role: 'user', content: 'Oi, Zaragod' },
        { role: 'assistant', content: 'Fala, aprendiz.' },
        { role: 'user', content: 'Onde mora o dragão?' }
      ]
    }, as: :json, headers: bearer_headers_for(user)

    expect(response).to have_http_status(:created)
    expect(client.messages).to have_received(:create) do |args|
      expect(args[:messages].map { |m| m[:role] }).to eq(%w[user assistant user])
      expect(args[:messages].last[:content]).to include('/home').and(include('Onde mora o dragão?'))
      contexto = args[:system_].last[:text]
      expect(contexto).to include('Stivi').and(include('Mora na torre.'))
      expect(contexto).not_to include('O rei é o vilão.')
    end
  end

  it 'no limite do dia: 429 sem chamar a API' do
    2.times { AssistenteUso.create!(user: user, modelo: 'claude-sonnet-5-5') }

    post '/api/v1/assistente', params: { pergunta: 'Posso agarrar com uma mão?' }, headers: bearer_headers_for(user)

    expect(response).to have_http_status(:too_many_requests)
    expect(response.parsed_body['errors']).to be_present
    expect(client.messages).not_to have_received(:create)
  end

  it 'sem a chave no servidor: 503' do
    ENV.delete('ANTHROPIC_API_KEY')
    post '/api/v1/assistente', params: { pergunta: 'O que é concentração?' }, headers: bearer_headers_for(user)
    expect(response).to have_http_status(:service_unavailable)
  end
end
