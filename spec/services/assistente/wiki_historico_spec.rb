# frozen_string_literal: true

require 'rails_helper'

# O histórico da Wiki (05/12/2026): cada gravação do ZaraGod guarda uma versão; o "Desfazer" volta ao retrato de antes.
RSpec.describe Assistente::WikiDoMestre do
  let(:editor) { create(:user, role: Role.find_by(name: 'Editor') || create(:role, name: 'Editor')) }
  let(:jogador) { create(:user) }
  let!(:deuses) { WikiSection.create!(slug: 'gods', label: 'Os Deuses', icon_name: 'Crown', built_in: true) }
  let(:wiki) { described_class.new(editor) }

  def grava(ferramenta, entrada)
    wiki.confirma(wiki.executa(ferramenta, entrada)[:proposta])
  end

  def desfaz(versao, quem = wiki)
    quem.confirma('acao' => 'desfaz', 'versao' => versao)
  end

  it 'guarda as versões e desfaz da mais nova para a mais velha; a criação some' do
    criada = grava('propoe_pagina', { 'secao' => 'gods', 'dados' => { 'name' => 'Solarius', 'title' => 'Aurora',
                                                                     'description' => 'Sol.', 'lore' => 'v1' } })
    editada = grava('edita_pagina', { 'secao' => 'gods', 'slug' => 'solarius', 'dados' => { 'lore' => 'v2' } })
    historico = wiki.executa('historico_da_wiki', { 'secao' => 'gods', 'slug' => 'solarius' })[:versoes]
    expect(historico.map { |v| v[:id] }).to eq([editada[:versao], criada[:versao]])

    expect { desfaz(criada[:versao]) }.to raise_error(Assistente::DadosDoUsuario::NaoEncontrado, /Mudou depois/)
    expect { described_class.new(jogador).confirma('acao' => 'desfaz', 'versao' => editada[:versao]) }
      .to raise_error(Assistente::DadosDoUsuario::NaoEncontrado, /editor/)

    desfaz(editada[:versao])
    expect(WikiArticle.find_by!(slug: 'solarius').data['lore']).to eq('v1')
    expect { desfaz(editada[:versao]) }.to raise_error(Assistente::DadosDoUsuario::NaoEncontrado, /já foi desfeita/)

    resultado = desfaz(criada[:versao])
    expect(WikiArticle.where(slug: 'solarius')).to be_empty
    expect(resultado[:caminho]).to eq('/wiki/deuses')
  end

  it 'a proposta de desfazer não grava; o confirmar desfaz' do
    grava('propoe_pagina', { 'secao' => 'gods', 'dados' => { 'name' => 'Umbra', 'title' => 'Sombra',
                                                            'description' => 'Noite.', 'lore' => 'v1' } })
    editada = grava('edita_pagina', { 'secao' => 'gods', 'slug' => 'umbra', 'dados' => { 'lore' => 'v2' } })
    proposta = wiki.executa('propoe_desfazer', { 'versao' => editada[:versao] })
    expect(proposta[:resumo]).to start_with('Desfazer: editar a página "Umbra"')
    expect(WikiArticle.find_by!(slug: 'umbra').data['lore']).to eq('v2')

    wiki.confirma(proposta[:proposta])
    expect(WikiArticle.find_by!(slug: 'umbra').data['lore']).to eq('v1')
    expect(WikiVersao.find(editada[:versao]).desfeita_em).to be_present
  end
end
