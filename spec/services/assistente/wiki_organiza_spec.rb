# frozen_string_literal: true

require 'rails_helper'

# Organizar, segredos, "citada em", revisão e edição de imagem da Wiki pelo ZaraGod (05/12/2026).
RSpec.describe Assistente::WikiDoMestre do
  let(:editor) { create(:user, role: Role.find_by(name: 'Editor') || create(:role, name: 'Editor')) }
  let(:jogador) { create(:user) }
  let!(:lendas) { WikiSection.create!(slug: 'lendas', label: 'Lendas', icon_name: 'BookOpen', built_in: false, position: 0) }
  let!(:cronicas) { WikiSection.create!(slug: 'cronicas', label: 'Crônicas', icon_name: 'Feather', built_in: false, position: 1) }
  let(:wiki) { described_class.new(editor) }

  def pagina(slug, content, secao = 'lendas', pos = 0)
    WikiArticle.create!(section: secao, slug: slug, position: pos, data: { 'title' => slug.capitalize, 'content' => content })
  end

  def grava(ferramenta, entrada)
    wiki.confirma(wiki.executa(ferramenta, entrada)[:proposta])
  end

  it 'reordena e move páginas com versão; o desfazer volta a ordem e a seção' do
    %w[a b c].each_with_index { |s, i| pagina(s, 'texto', 'lendas', i) }
    ordem = grava('organiza_paginas', { 'secao' => 'lendas', 'ordem' => %w[c a] })
    expect(WikiArticle.in_section('lendas').ordered.pluck(:slug)).to eq(%w[c a b])

    movida = grava('move_pagina', { 'secao' => 'lendas', 'slug' => 'a', 'para' => 'cronicas' })
    expect(movida[:caminho]).to eq('/wiki/c/cronicas/ver/a')
    expect { wiki.confirma('acao' => 'desfaz', 'versao' => ordem[:versao]) }.not_to raise_error
    expect(WikiArticle.in_section('lendas').ordered.pluck(:slug)).to eq(%w[b c])

    wiki.confirma('acao' => 'desfaz', 'versao' => movida[:versao])
    expect(WikiArticle.find_by!(slug: 'a').section).to eq('lendas')
    expect(WikiArticle.in_section('lendas').ordered.pluck(:slug)).to eq(%w[a b c])
  end

  it 'o segredo só para quem escreve; citada_em e a revisão acham ligações e links quebrados' do
    pagina('dragao', "Voa.\n\n:::segredo\nÉ o rei disfarçado.\n:::\n\nFim.")
    pagina('rei', 'Ver [o dragão](/wiki/c/lendas/ver/dragao) e [a torre](/wiki/c/lendas/ver/torre).', 'lendas', 1)

    lida = wiki.executa('paginas_da_wiki', { 'secao' => 'lendas', 'slug' => 'dragao' })
    expect(lida[:dados]['content']).to include('rei disfarçado')
    expect(lida[:citada_em].map { |c| c[:slug] }).to eq(%w[rei])
    do_jogador = described_class.new(jogador).executa('paginas_da_wiki', { 'secao' => 'lendas', 'slug' => 'dragao' })
    expect(do_jogador[:dados]['content']).not_to include('disfarçado')
    expect(do_jogador[:dados]['content']).to include('Fim.')

    revisao = wiki.executa('revisao_da_wiki', {})
    expect(revisao[:links_quebrados]).to eq([{ secao: 'lendas', slug: 'rei', link: '/wiki/c/lendas/ver/torre' }])
    expect(revisao[:ninguem_cita]).to eq(%w[lendas/rei])
  end

  it 'o link que só existe num segredo não aparece para o jogador, nem em citada_em nem na revisão' do
    pagina('dragao', 'Voa.')
    pagina('rei', "Reina.\n\n::: Segredo\n[É ele](/wiki/c/lendas/ver/dragao), na [torre](/wiki/c/lendas/ver/torre).\n:::",
           'lendas', 1)
    alvo = { 'secao' => 'lendas', 'slug' => 'dragao' }
    expect(wiki.executa('paginas_da_wiki', alvo)[:citada_em].map { |c| c[:slug] }).to eq(%w[rei])
    expect(wiki.executa('revisao_da_wiki', {})[:links_quebrados].size).to eq(1)

    do_jogador = described_class.new(jogador)
    expect(do_jogador.executa('paginas_da_wiki', alvo)[:citada_em]).to eq([])
    expect(do_jogador.executa('revisao_da_wiki', {})[:links_quebrados]).to eq([])
  end

  it 'edita_imagem tira o fundo liso e guarda a PNG nova' do
    png, = Open3.capture2('convert', '-size', '40x40', 'xc:white', '-fill', 'red', '-draw', 'rectangle 10,10 29,29',
                          'png:-', binmode: true)
    editor_com_anexo = described_class.new(editor, imagens: { 1 => { bytes: png, tipo: 'image/png', nome: 'x.png' } })
    saida = editor_com_anexo.executa('edita_imagem', { 'imagem' => 'anexo:1' })
    blob = ActiveStorage::Blob.find_signed(saida[:imagem][%r{blobs/(?:redirect/)?([^/]+)/}, 1])
    tamanho, = Open3.capture2('convert', '-', '-format', '%wx%h %[pixel:p{0,0}]', 'info:-',
                              stdin_data: blob.download, binmode: true)
    expect(tamanho).to start_with('20x20')
    expect { described_class.new(jogador, imagens: { 1 => { bytes: png } }).executa('edita_imagem', { 'imagem' => 'anexo:1' }) }
      .to raise_error(Assistente::DadosDoUsuario::NaoEncontrado)
  end
end
