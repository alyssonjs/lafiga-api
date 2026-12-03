# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'O ZaraGod no admin (a personalidade e a wiki)', type: :request do
  let(:dm_role) { Role.find_by(name: 'DM') || create(:role, name: 'DM') }
  let(:mestre) { create(:user, role: dm_role) }
  let(:jogador) { create(:user) }
  let(:texto_do_claude) { 'Arrumei essa bagunça, aprendiz.' }
  let(:resposta_do_claude) do
    double(
      stop_reason: :end_turn,
      model: :'claude-sonnet-5-5',
      content: [double(type: :text, text: texto_do_claude)],
      usage: double(input_tokens: 1200, output_tokens: 300, cache_read_input_tokens: 0, cache_creation_input_tokens: 0)
    )
  end
  let(:client) { double(messages: double(create: resposta_do_claude)) }

  before { allow(Anthropic::Client).to receive(:new).and_return(client) }
  around do |exemplo|
    antes = ENV.to_h.slice('ANTHROPIC_API_KEY')
    ENV['ANTHROPIC_API_KEY'] = 'chave-de-teste'
    exemplo.run
  ensure
    antes.key?('ANTHROPIC_API_KEY') ? ENV['ANTHROPIC_API_KEY'] = antes['ANTHROPIC_API_KEY'] : ENV.delete('ANTHROPIC_API_KEY')
  end

  describe 'a personalidade' do
    it 'jogador: 403' do
      get '/api/v1/admin/assistente/configuracao', headers: bearer_headers_for(jogador)
      expect(response).to have_http_status(:forbidden)
    end

    it 'o mestre troca, o chat passa a usar e o texto vazio volta ao padrão' do
      patch '/api/v1/admin/assistente/configuracao',
            params: { configuracao: { personalidade: 'Você é ZARAGOD, um mago sereno e educado.' } },
            as: :json, headers: bearer_headers_for(mestre)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['configuracao']).to include('personalizada' => true,
                                                              'personalidade' => include('sereno'))

      post '/api/v1/assistente', params: { pergunta: 'Oi' }, headers: bearer_headers_for(jogador)
      expect(client.messages).to have_received(:create) do |args|
        fixo = args[:system_].first[:text]
        expect(fixo).to include('sereno e educado').and(include('OS SEUS LIMITES'))
        expect(fixo).not_to include('Fala palavrão à vontade')
      end

      patch '/api/v1/admin/assistente/configuracao', params: { configuracao: { personalidade: '  ' } },
                                                     as: :json, headers: bearer_headers_for(mestre)
      expect(response.parsed_body['configuracao']['personalizada']).to be(false)
      expect(response.parsed_body['configuracao']['personalidade']).to eq(Assistente::Persona::PERSONALIDADE_PADRAO)
    end
  end

  describe 'a wiki' do
    let(:texto_do_claude) { "Pronto, ficou digno de um bardo.\n\n<artigo>\n# Reinos\n\n## Valdor\n\n![Mapa](https://x.com/m.png)\n</artigo>" }

    it 'jogador: 403' do
      post '/api/v1/admin/assistente/wiki', params: { mensagens: [{ role: 'user', content: 'formata' }] },
                                            as: :json, headers: bearer_headers_for(jogador)
      expect(response).to have_http_status(:forbidden)
    end

    it 'o mestre pede: 201 com o comentário e o artigo separados, o artigo atual vai como dado e o uso é da wiki' do
      post '/api/v1/admin/assistente/wiki', params: {
        mensagens: [{ role: 'user', content: 'Formata e põe o mapa: https://x.com/m.png' }],
        conteudo: "# Reinos\nvaldor e um reino", secao: 'reinos', titulo: 'Reinos'
      }, as: :json, headers: bearer_headers_for(mestre)

      expect(response).to have_http_status(:created)
      corpo = response.parsed_body['resposta']
      expect(corpo['comentario']).to eq('Pronto, ficou digno de um bardo.')
      expect(corpo['artigo']).to eq("# Reinos\n\n## Valdor\n\n![Mapa](https://x.com/m.png)")
      expect(AssistenteUso.last.tipo).to eq('wiki')
      expect(client.messages).to have_received(:create) do |args|
        expect(args[:system_].first[:text]).to include('NA WIKI')
        expect(args[:messages].last[:content]).to include('<artigo_atual').and(include('valdor e um reino'))
      end
    end
  end
end
