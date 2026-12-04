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
        { role: 'assistant', content: 'Fala, aprendiz.',
          assinatura: Assistente::Responde.assina(user, 'Fala, aprendiz.') },
        { role: 'user', content: 'Onde mora o dragão?' }
      ]
    }, as: :json, headers: bearer_headers_for(user)

    expect(response).to have_http_status(:created)
    expect(response.parsed_body.dig('resposta', 'assinatura')).to be_present
    expect(client.messages).to have_received(:create) do |args|
      expect(args[:messages].map { |m| m[:role] }).to eq(%w[user assistant user])
      expect(args[:messages].last[:content]).to include('/home').and(include('Onde mora o dragão?'))
      contexto = args[:system_].last[:text]
      expect(contexto).to include('Stivi').and(include('Mora na torre.'))
      expect(contexto).not_to include('O rei é o vilão.')
    end
  end

  it 'lê as próximas sessões pela ferramenta, só as que o usuário vê, e soma os tokens num uso só' do
    meu = create(:group, name: 'Os Perdidos')
    create(:character, user: user, group: meu, name: 'Stivi')
    create(:schedule, group: meu, title: 'A Torre do Dragão', scheduled_time: '20:00')
    create(:schedule, group: create(:group), title: 'Mesa dos Outros')
    chamada = double(type: :tool_use, id: 't1', name: :sessoes, input: { 'quando' => 'proximas' })
    uso = double(input_tokens: 500, output_tokens: 20, cache_read_input_tokens: 0, cache_creation_input_tokens: 0)
    messages = double
    allow(messages).to receive(:create).and_return(
      double(stop_reason: :tool_use, model: :'claude-sonnet-5-5', content: [chamada], usage: uso),
      double(stop_reason: :end_turn, model: :'claude-sonnet-5-5', content: [double(type: :text, text: 'Na Torre!')], usage: uso)
    )
    allow(Anthropic::Client).to receive(:new).and_return(double(messages: messages))

    post '/api/v1/assistente', params: { pergunta: 'Qual a próxima sessão?' }, headers: bearer_headers_for(user)

    expect(response).to have_http_status(:created)
    expect(response.parsed_body['resposta']['texto']).to eq('Na Torre!')
    expect(AssistenteUso.last.input_tokens).to eq(1000)
    expect(messages).to have_received(:create).with(hash_including(
      system_: [anything, hash_including(text: include('A Torre do Dragão').and(satisfy { |t| !t.include?('Mesa dos Outros') }))]
    )).twice
    expect(messages).to have_received(:create).with(hash_including(messages: include(
      hash_including(role: 'user', content: [hash_including(tool_use_id: 't1',
                                                            content: include('A Torre do Dragão').and(satisfy { |t| !t.include?('Mesa dos Outros') }))])
    ))).at_least(:once) # a mesma lista (a conversa cresce) nas duas chamadas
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

  it 'confirmar a página da Wiki: o editor grava (com lista nos dados); o jogador recebe 422' do
    WikiSection.create!(slug: 'gods', label: 'Os Deuses', icon_name: 'Crown', built_in: true)
    editor = create(:user, role: Role.find_by(name: 'Editor') || create(:role, name: 'Editor'))
    proposta = { acao: 'cria_pagina', secao: 'gods', dados: { name: 'Solarius', domains: %w[Luz Vida] } }

    post '/api/v1/assistente/confirmar', params: { proposta: proposta }, as: :json, headers: bearer_headers_for(user)
    expect(response).to have_http_status(:unprocessable_entity)

    post '/api/v1/assistente/confirmar', params: { proposta: proposta }, as: :json, headers: bearer_headers_for(editor)
    expect(response).to have_http_status(:ok)
    expect(WikiArticle.find_by!(slug: 'solarius').data['domains']).to eq(%w[Luz Vida])
  end

  it 'confirmar a anotação do diário: grava só onde quem clica tem personagem e manda ao diário da sessão' do
    grupo = create(:group, name: 'Os Perdidos')
    create(:character, user: user, group: grupo, name: 'Stivi')
    sessao = create(:schedule, group: grupo, title: 'A Torre')
    proposta = { acao: 'anota', grupo_id: grupo.id, titulo: 'O dragão', texto: 'Mora na torre.' }

    post '/api/v1/assistente/confirmar', params: { proposta: proposta }, as: :json, headers: bearer_headers_for(create(:user))
    expect(response).to have_http_status(:unprocessable_entity)

    post '/api/v1/assistente/confirmar', params: { proposta: proposta }, as: :json, headers: bearer_headers_for(user)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig('resultado', 'caminho')).to eq("/sessions/#{sessao.id}#diario")
    expect(grupo.campaign_notes.pluck(:title)).to eq(['O dragão'])
  end

  describe 'a conversa guardada (04/12/2026)' do
    it 'guarda a pergunta e a resposta, e devolve as últimas 20 com tem_mais' do
      post '/api/v1/assistente', params: { mensagens: [{ role: 'user', content: 'Vantagem anula?' }] },
                                 headers: bearer_headers_for(user)
      expect(AssistenteMensagem.where(user: user).pluck(:role, :content))
        .to eq([%w[user Vantagem\ anula?], ['assistant', 'Sim: a vantagem anula a desvantagem.']])

      22.times { |i| AssistenteMensagem.create!(user: user, role: 'user', content: "p#{i}") }
      get '/api/v1/assistente/mensagens', headers: bearer_headers_for(user)
      corpo = response.parsed_body
      expect(corpo['mensagens'].size).to eq(20)
      expect(corpo['mensagens'].last['content']).to eq('p21')
      expect(corpo['tem_mais']).to be(true)

      get '/api/v1/assistente/mensagens', params: { antes: corpo['mensagens'].first['id'] }, headers: bearer_headers_for(user)
      expect(response.parsed_body['mensagens'].map { |m| m['content'] })
        .to eq(['Vantagem anula?', 'Sim: a vantagem anula a desvantagem.', 'p0', 'p1'])
      expect(response.parsed_body['tem_mais']).to be(false)
    end

    it 'expurga as mais antigas a partir de 500' do
      stub_const('AssistenteMensagem::GUARDADAS', 4)
      3.times { |i| AssistenteMensagem.create!(user: user, role: 'user', content: "velha#{i}") }
      AssistenteMensagem.guarda_a_troca!(user, 'nova', { texto: 'resposta', assinatura: 'x' })
      expect(AssistenteMensagem.where(user: user).order(:id).pluck(:content)).to eq(%w[velha1 velha2 nova resposta])
    end
  end
end
