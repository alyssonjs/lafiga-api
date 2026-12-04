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

  it 'resposta sem texto: pede o texto numa rodada a mais e, se vier vazia de novo, grava a fala de reserva (nunca 422)' do
    uso = double(input_tokens: 100, output_tokens: 10, cache_read_input_tokens: 0, cache_creation_input_tokens: 0)
    vazia = double(stop_reason: :end_turn, model: :'claude-sonnet-5-5', content: [], usage: uso)
    messages = double
    allow(messages).to receive(:create).and_return(vazia,
      double(stop_reason: :end_turn, model: :'claude-sonnet-5-5', content: [double(type: :text, text: 'Os deuses!')], usage: uso))
    allow(Anthropic::Client).to receive(:new).and_return(double(messages: messages))

    post '/api/v1/assistente', params: { pergunta: 'Fale dos deuses' }, headers: bearer_headers_for(user)
    expect(response).to have_http_status(:created)
    expect(response.parsed_body['resposta']['texto']).to eq('Os deuses!')

    allow(messages).to receive(:create).and_return(vazia)
    post '/api/v1/assistente', params: { pergunta: 'De novo' }, headers: bearer_headers_for(user)
    expect(response).to have_http_status(:created)
    expect(AssistenteMensagem.last.content).to eq(Assistente::Responde::RESPOSTA_VAZIA)
  end

  it 'leu a wiki e voltou vazia no teto: a rodada extra leva o pedido do texto junto do tool_result e o dobro do teto' do
    uso = double(input_tokens: 100, output_tokens: 10, cache_read_input_tokens: 0, cache_creation_input_tokens: 0)
    leitura = double(type: :tool_use, id: 'tu_1', name: 'secoes_da_wiki', input: {})
    pedidos = []
    respostas = [double(stop_reason: :tool_use, model: :'claude-sonnet-5-5', content: [leitura], usage: uso),
                 double(stop_reason: :max_tokens, model: :'claude-sonnet-5-5', content: [], usage: uso),
                 double(stop_reason: :end_turn, model: :'claude-sonnet-5-5',
                        content: [double(type: :text, text: 'Naali, a dos rios.')], usage: uso)]
    messages = double
    allow(messages).to receive(:create) { |**p| pedidos << Marshal.load(Marshal.dump(p.except(:tools))); respostas.shift }
    allow(Anthropic::Client).to receive(:new).and_return(double(messages: messages))

    post '/api/v1/assistente', params: { pergunta: 'Quero saber mais sobre Naali' }, headers: bearer_headers_for(user)
    expect(response.parsed_body['resposta']['texto']).to eq('Naali, a dos rios.')
    expect(pedidos.size).to eq(3)
    ultima = pedidos.last[:messages].last
    expect(ultima[:content].map { |b| b[:type] }).to eq(%w[tool_result text])
    expect(ultima[:content].last[:text]).to eq(Assistente::Responde::PEDIDO_DO_TEXTO)
    expect(pedidos.last[:max_tokens]).to eq(pedidos[1][:max_tokens] * 2)
    expect(pedidos.last[:tool_choice]).to eq(type: :none)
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

  describe 'os anexos: imagem, PDF e planilha (04/12/2026)' do
    let(:pedidos) { [] }

    before do
      allow(client.messages).to receive(:create) { |**pedido| pedidos << pedido; resposta_do_claude }
    end

    # Um ZIP mínimo (deflate cru), como o Excel salva o XLSX.
    def zip(arquivos)
      locais = +''.b
      central = +''.b
      arquivos.each do |nome, conteudo|
        deflator = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS)
        compactado = deflator.deflate(conteudo, Zlib::FINISH)
        deflator.close
        cabeca = [8, 0, 0, Zlib.crc32(conteudo), compactado.bytesize, conteudo.bytesize, nome.bytesize, 0].pack('vvvVVVvv')
        central << "PK\x01\x02".b << [20, 20, 0].pack('vvv') << cabeca << [0, 0, 0, 0, locais.bytesize].pack('vvvVV') << nome.b
        locais << "PK\x03\x04".b << [20, 0].pack('vv') << cabeca << nome.b << compactado
      end
      locais + central + "PK\x05\x06".b + [0, 0, arquivos.size, arquivos.size, central.bytesize, locais.bytesize, 0].pack('vvvvVVv')
    end

    def anexo(nome, bytes)
      { nome: nome, tipo: 'qualquer', dados: Base64.strict_encode64(bytes) }
    end

    def pergunta_com(*anexos)
      post '/api/v1/assistente', params: { mensagens: [{ role: 'user', content: 'Leia o anexo.' }], anexos: anexos },
                                 as: :json, headers: bearer_headers_for(user)
    end

    it 'imagem e PDF viram blocos antes do texto; a conversa guarda só os nomes' do
      png = "\x89PNG\r\n\x1A\n".b + 'resto'.b
      pergunta_com(anexo('mapa.png', png), anexo('ficha.pdf', '%PDF-1.4 conteudo'))

      expect(response).to have_http_status(:created)
      conteudo = pedidos.last[:messages].last[:content]
      expect(conteudo.map { |b| b[:type] }).to eq(%w[text image document text])
      expect(conteudo[0][:text]).to include('mapa.png', '`anexo:1`')
      expect(conteudo[1][:source]).to include(media_type: 'image/png', data: Base64.strict_encode64(png))
      expect(conteudo[2]).to include(title: 'ficha.pdf')
      expect(conteudo[2][:source][:media_type]).to eq('application/pdf')
      expect(conteudo[3][:text]).to eq('Leia o anexo.')
      expect(AssistenteMensagem.where(user: user, role: 'user').last.content).to eq("📎 mapa.png, ficha.pdf\n\nLeia o anexo.")
    end

    it 'o anexo que volta de outra pergunta vai ao Claude, com mais tokens, mas não se repete na conversa' do
      pergunta_com(anexo('ficha.pdf', '%PDF-1.4 conteudo').merge(ja_enviado: true), anexo('nota.txt', 'oi'))

      expect(response).to have_http_status(:created)
      expect(pedidos.last[:messages].last[:content].map { |b| b[:type] }).to eq(%w[document document text])
      expect(pedidos.last[:max_tokens]).to eq(Assistente::Responde::MAX_TOKENS_COM_ANEXO)
      expect(AssistenteMensagem.where(user: user, role: 'user').last.content).to eq("📎 nota.txt\n\nLeia o anexo.")
    end

    it 'a planilha XLSX vira CSV por aba (strings compartilhadas, células puladas)' do
      ns = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"'
      xlsx = zip(
        'xl/workbook.xml' => %(<workbook #{ns} xmlns:r="r"><sheets><sheet name="Loot" sheetId="1" r:id="rId1"/></sheets></workbook>),
        'xl/_rels/workbook.xml.rels' => '<Relationships xmlns="x"><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>',
        'xl/sharedStrings.xml' => %(<sst #{ns}><si><t>Item</t></si><si><t>Ouro, PO</t></si><si><t>Espada</t></si></sst>),
        'xl/worksheets/sheet1.xml' => %(<worksheet #{ns}><sheetData>) +
          '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c></row>' \
          '<row r="2"><c r="A2" t="s"><v>2</v></c><c r="C2"><v>15</v></c></row></sheetData></worksheet>'
      )
      pergunta_com(anexo('tesouro.xlsx', xlsx))

      expect(response).to have_http_status(:created)
      documento = pedidos.last[:messages].last[:content].first
      expect(documento).to include(type: 'document', title: 'tesouro.xlsx')
      expect(documento[:source]).to include(type: 'text', data: "## Aba: Loot\nItem,,\"Ouro, PO\"\nEspada,,15")
    end

    it 'tipo desconhecido ou anexos demais: 422 sem chamar o Claude' do
      pergunta_com(anexo('virus.exe', "MZ\x90\x00".b))
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['errors']).to include('Não sei ler virus.exe')

      pergunta_com(*Array.new(6) { |i| anexo("n#{i}.txt", 'oi') })
      expect(response).to have_http_status(:unprocessable_entity)
      expect(pedidos).to be_empty
    end
  end
end
