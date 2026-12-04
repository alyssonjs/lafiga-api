# frozen_string_literal: true

require 'rails_helper'

# A Wiki pelo ZaraGod (03/12/2026): o modelo só PROPÕE; o "Confirmar" grava com as permissões das telas.
RSpec.describe Assistente::WikiDoMestre do
  let(:mestre) { create(:user, role: Role.find_by(name: 'DM') || create(:role, name: 'DM')) }
  let(:editor) { create(:user, role: Role.find_by(name: 'Editor') || create(:role, name: 'Editor')) }
  let(:jogador) { create(:user) }
  let!(:deuses) { WikiSection.create!(slug: 'gods', label: 'Os Deuses', icon_name: 'Crown', built_in: true) }

  it 'o editor propõe a página sem gravar; o confirmar grava; editar ajusta só os campos pedidos' do
    wiki = described_class.new(editor)
    proposta = wiki.executa('propoe_pagina', { 'secao' => 'gods',
                                               'dados' => { 'name' => 'Solarius', 'title' => 'O Senhor da Aurora',
                                                            'description' => 'Deus do sol.', 'lore' => 'Antigo.',
                                                            'domains' => %w[Luz Vida] } })
    expect(WikiArticle.count).to eq(0)
    expect(proposta[:tipo]).to eq('wiki')
    expect(proposta[:resumo]).to include('Solarius')

    gravada = wiki.confirma(proposta[:proposta])
    expect(gravada[:caminho]).to eq('/wiki/deuses/ver/solarius')
    artigo = WikiArticle.find_by!(section: 'gods', slug: 'solarius')
    expect(artigo.data['domains']).to eq(%w[Luz Vida])

    ajuste = wiki.executa('edita_pagina', { 'secao' => 'gods', 'slug' => 'solarius',
                                            'dados' => { 'lore' => 'Nasceu da primeira aurora.', 'title' => nil } })
    wiki.confirma(ajuste[:proposta])
    expect(artigo.reload.data).to include('name' => 'Solarius', 'lore' => 'Nasceu da primeira aurora.')
    expect(artigo.data).not_to have_key('title')
  end

  it 'seção é só do mestre; o jogador não escreve nem por proposta forjada' do
    expect { described_class.new(editor).executa('propoe_secao', { 'nome' => 'Bestiário' }) }
      .to raise_error(Assistente::DadosDoUsuario::NaoEncontrado, /mestre/)

    proposta = described_class.new(mestre).executa('propoe_secao', { 'nome' => 'Bestiário', 'icone' => 'Skull' })
    described_class.new(mestre).confirma(proposta[:proposta])
    expect(WikiSection.find_by!(slug: 'bestiario')).to have_attributes(label: 'Bestiário', built_in: false)

    forjada = { 'acao' => 'cria_pagina', 'secao' => 'gods', 'dados' => { 'name' => 'Falso' } }
    expect { described_class.new(jogador).confirma(forjada) }
      .to raise_error(Assistente::DadosDoUsuario::NaoEncontrado, /editor/)
    expect { described_class.new(mestre).confirma({ 'acao' => 'apaga_pagina' }) }
      .to raise_error(Assistente::DadosDoUsuario::NaoEncontrado)
    expect(WikiArticle.count).to eq(0)
  end

  it 'a imagem anexada (anexo:N) vira a URL guardada na capa e no texto, sem duplicar o arquivo' do
    WikiSection.create!(slug: 'cronicas', label: 'Crônicas', icon_name: 'Skull', built_in: false)
    png = "\x89PNG\r\n\x1A\n".b + ('p' * 64)
    wiki = described_class.new(editor, imagens: { 1 => { bytes: png, tipo: 'image/png', nome: 'Solarius.png' } })
    proposta = wiki.executa('propoe_pagina', { 'secao' => 'cronicas',
                                               'dados' => { 'title' => 'Solarius', 'image' => 'anexo:1',
                                                            'content' => "> A aurora.\n\n![O sol](anexo:1)" } })
    dados = proposta[:proposta]['dados']
    expect(dados['image']).to start_with('/rails/active_storage/blobs/')
    expect(dados['content']).to include("![O sol](#{dados['image']})")
    expect(ActiveStorage::Blob.count).to eq(1)

    wiki.confirma(proposta[:proposta])
    expect(WikiArticle.find_by!(section: 'cronicas', slug: 'solarius').data['image']).to eq(dados['image'])
    expect { wiki.executa('propoe_pagina', { 'secao' => 'cronicas', 'dados' => { 'title' => 'X', 'content' => 'y', 'image' => 'anexo:2' } }) }
      .to raise_error(Assistente::DadosDoUsuario::NaoEncontrado, /anexo:2/)
  end

  it 'na seção criada pelo mestre a página precisa de título e texto' do
    WikiSection.create!(slug: 'cronicas', label: 'Crônicas', icon_name: 'Skull', built_in: false)
    wiki = described_class.new(editor)
    expect { wiki.executa('propoe_pagina', { 'secao' => 'cronicas', 'dados' => { 'summary' => '', 'tags' => ['x'] } }) }
      .to raise_error(Assistente::DadosDoUsuario::NaoEncontrado, /title/)
    expect { wiki.executa('propoe_pagina', { 'secao' => 'cronicas', 'dados' => { 'title' => 'A Queda' } }) }
      .to raise_error(Assistente::DadosDoUsuario::NaoEncontrado, /content/)

    proposta = wiki.executa('propoe_pagina', { 'secao' => 'cronicas',
                                               'dados' => { 'title' => 'A Queda', 'content' => '## O início' } })
    expect(wiki.confirma(proposta[:proposta])[:caminho]).to eq('/wiki/c/cronicas/ver/a-queda')
  end

  it 'qualquer um lê a página; os dados só aceitam texto ou lista de textos' do
    WikiArticle.create!(section: 'gods', slug: 'umbra', data: { 'name' => 'Umbra', 'lore' => 'Sombra.' })
    lida = described_class.new(jogador).executa('paginas_da_wiki', { 'secao' => 'gods', 'slug' => 'umbra' })
    expect(lida[:dados]).to eq('name' => 'Umbra', 'lore' => 'Sombra.')

    expect do
      described_class.new(editor).executa('edita_pagina', { 'secao' => 'gods', 'slug' => 'umbra',
                                                            'dados' => { 'lore' => { 'x' => 1 } } })
    end.to raise_error(Assistente::DadosDoUsuario::NaoEncontrado, /texto/)
  end
end
