# frozen_string_literal: true

require 'rails_helper'

# /vila/magias (doc 52 C6.2a): o livro de espaços único do sobrevivente.
RSpec.describe 'Api::V1::Player::GroupMagiasController', type: :request do
  let(:dono) { create(:user) }
  let(:base) { "/api/v1/player/servidores/#{@servidor.id}/vila/magias" }
  let(:ficha) { create(:sheet, character: create(:character, user: dono)) }
  let(:alheia) { create(:sheet, character: create(:character, user: create(:user))) }

  before do
    @servidor, = Servidores::Cria.call(user: dono, semente: 7)
    post "/api/v1/player/servidores/#{@servidor.id}/vila/entrar", headers: bearer_headers_for(dono), as: :json
    @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono)
    allow(SpellRules).to receive(:standard_slot_table).and_return(Hash.new(0).merge('1' => 1))
    allow(SpellRules).to receive(:pact_magic).and_return({ level: 0, slots: 0 })
  end

  def pede(verbo, caminho, corpo = {})
    opcoes = verbo == :get ? {} : { as: :json }
    send(verbo, "#{base}#{caminho}", params: corpo, headers: bearer_headers_for(dono), **opcoes)
    response.parsed_body
  end

  it '200 com o livro: lê, gasta e devolve' do
    corpo = pede(:post, '/gasta', sheet_id: ficha.id, circulo: 1, chave: 'abc')
    expect(response).to have_http_status(:ok), corpo.to_s
    expect(corpo['livro']['espacos']).to eq([{ 'circulo' => 1, 'total' => 1, 'gastos' => 1 }])
    expect(corpo['livro']).to include('pacto' => nil, 'recuperacao_arcana_usada' => false, 'ficha_id' => ficha.id)
    corpo = pede(:post, '/devolve', chave: 'abc')
    expect(corpo['livro']['espacos'].first['gastos']).to eq(0)
    corpo = pede(:get, '', sheet_id: ficha.id)
    expect(response).to have_http_status(:ok)
    expect(corpo['livro']['espacos'].first['total']).to eq(1)
  end

  it '422 sem espaço' do
    pede(:post, '/gasta', sheet_id: ficha.id, circulo: 1)
    corpo = pede(:post, '/gasta', sheet_id: ficha.id, circulo: 1)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors']).to eq('sem espaço de 1º círculo')
  end

  it '403 com a ficha de outra conta' do
    pede(:post, '/gasta', sheet_id: alheia.id, circulo: 1)
    expect(response).to have_http_status(:forbidden)
  end

  it 'gasta com a mesma chave não gasta de novo' do
    2.times { pede(:post, '/gasta', sheet_id: ficha.id, circulo: 1, chave: 'k') }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['livro']['espacos'].first['gastos']).to eq(1)
  end

  it '422 ao devolver sem chave ou sem recibo' do
    corpo = pede(:post, '/devolve', circulo: 1)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors']).to be_present
    corpo = pede(:post, '/devolve', chave: 'nunca')
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors']).to eq('esse gasto não existe')
  end

  it 'o GET não amarra a ficha; o gasto amarra' do
    corpo = pede(:get, '', sheet_id: ficha.id)
    expect(corpo['livro']['ficha_id']).to be_nil
    expect(@sobrevivente.reload.tutorial['ficha_da_caca']).to be_nil
    pede(:post, '/gasta', sheet_id: ficha.id, circulo: 1)
    expect(@sobrevivente.reload.tutorial['ficha_da_caca']).to eq(ficha.id)
    expect(pede(:get, '')['livro']['ficha_id']).to eq(ficha.id)
  end

  it 'sem ficha, o teto vem da classe (Mago: 2 de 1º)' do
    allow(SpellRules).to receive(:standard_slot_table).and_call_original
    @sobrevivente.update!(classe: 'wizard')
    corpo = pede(:get, '')
    expect(response).to have_http_status(:ok)
    expect(corpo['livro']['espacos']).to eq([{ 'circulo' => 1, 'total' => 2, 'gastos' => 0 }])
    expect(corpo['livro']['ficha_id']).to be_nil
    corpo = pede(:post, '/gasta', circulo: 1)
    expect(corpo['livro']['espacos'].first['gastos']).to eq(1)
  end

  it 'concentra grava no livro e encerra solta (C6.2d)' do
    minuto = @servidor.mundo.minuto_em(Time.current)
    corpo = pede(:post, '/concentra', magia: 'pele-de-arvore', ate_min: minuto + 60.4)
    expect(response).to have_http_status(:ok), corpo.to_s
    expect(corpo['concentracao']).to include('magia' => 'pele-de-arvore')
    expect(corpo['magias']['concentracao']).to include('magia' => 'pele-de-arvore')
    corpo = pede(:post, '/concentra', magia: 'escudo-da-fe', ate_min: 1)
    expect(response).to have_http_status(:unprocessable_entity)
    pede(:post, '/concentra', magia: 'pele-de-arvore', ate_min: minuto + 5000)
    expect(response).to have_http_status(:unprocessable_entity)
    corpo = pede(:post, '/encerra', motivo: 'tr')
    expect(response).to have_http_status(:ok)
    expect(corpo).to include('encerrou' => true)
    expect(corpo['magias']).not_to include('concentracao')
  end

  it '(Fable 2ª #12/#10) concentra e encerra publicam o evento `caca` só quando o estado muda' do
    Servidores::Eventos::Armazem.limpa!
    minuto = @servidor.mundo.minuto_em(Time.current)
    canal = "servidor_eventos_#{@servidor.id}"
    expect { pede(:post, '/concentra', magia: 'pele-de-arvore', ate_min: minuto + 60.4) }.to have_broadcasted_to(canal).with { |msg|
      dados = (msg['payload'] || msg[:payload]).with_indifferent_access
      expect(dados).to include(tipo: 'caca')
      expect(dados[:dados]).to include(acao: 'concentracao')
    }
    expect { pede(:post, '/concentra', magia: 'pele-de-arvore', ate_min: minuto + 60.4) }.not_to have_broadcasted_to(canal)
    expect { pede(:post, '/encerra', motivo: 'tr') }.to have_broadcasted_to(canal)
    expect { pede(:post, '/encerra', motivo: 'tr') }.not_to have_broadcasted_to(canal)
  end
end
