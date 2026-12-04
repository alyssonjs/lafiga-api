# frozen_string_literal: true

require 'rails_helper'

# O contexto da sessão no ZaraGod (04/12/2026): pelas permissões das telas; o mestre vê as notas e o que é dele.
RSpec.describe Assistente::ContextoDaSessao do
  let(:dm_role) { Role.find_by(name: 'DM') || create(:role, name: 'DM') }
  let(:jogador) { create(:user) }
  let(:mestre) { create(:user, role: dm_role) }
  let(:grupo) { create(:group) }
  let!(:meu) { create(:character, user: jogador, group: grupo, name: 'Stivi') }
  let!(:dele) { create(:character, user: create(:user), group: grupo, name: 'Borin') }
  let!(:sessao) do
    create(:schedule, group: grupo, title: 'A Torre', dm_notes: 'O rei é o vilão.').tap do |s|
      s.characters << [meu, dele]
    end
  end

  it 'lê o id da sessão da página' do
    expect(described_class.sessao_da_pagina('/sessions/150/play')).to eq(150)
    expect(described_class.sessao_da_pagina('/home')).to be_nil
  end

  it 'o mestre recebe a sessão, as notas do mestre e as fichas de todos os personagens da mesa' do
    texto = described_class.call(mestre, sessao.id)
    expect(texto).to include('A Torre', 'o MESTRE', 'O rei é o vilão.', '"nome":"Stivi"', '"nome":"Borin"')
  end

  it 'o jogador recebe a própria ficha, só o nome dos outros e nada das notas do mestre; sessão alheia = nil' do
    texto = described_class.call(jogador, sessao.id)
    expect(texto).to include('"nome":"Stivi"', 'Borin (id')
    expect(texto).not_to include('"nome":"Borin"', 'vilão')

    privada = create(:schedule, group: create(:group), title: 'Teste do mestre', sandbox: true)
    expect(described_class.call(jogador, privada.id)).to be_nil
  end

  it 'o chat oferece abre_o_criador só ao mestre dentro da sessão' do
    ferramentas = ->(user, pagina) { Assistente::Responde.new(user: user, pergunta: 'oi', pagina: pagina).send(:ferramentas) }
    nomes = ->(lista) { lista.map { |f| f[:name] } }
    expect(nomes.call(ferramentas.call(mestre, "/sessions/#{sessao.id}/play"))).to include('abre_o_criador')
    expect(nomes.call(ferramentas.call(mestre, '/home'))).not_to include('abre_o_criador')
    expect(nomes.call(ferramentas.call(jogador, "/sessions/#{sessao.id}/play"))).not_to include('abre_o_criador')
  end
end
