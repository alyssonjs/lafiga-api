# frozen_string_literal: true

require 'rails_helper'

# As leituras do ZaraGod (03/12/2026): o mesmo escopo das telas; o jogador só o dele, o mestre tudo.
RSpec.describe Assistente::DadosDoUsuario do
  let(:dm_role) { Role.find_by(name: 'DM') || create(:role, name: 'DM') }
  let(:jogador) { create(:user) }
  let(:mestre) { create(:user, role: dm_role) }
  let(:grupo) { create(:group) }
  let!(:meu) { create(:character, user: jogador, group: grupo, name: 'Stivi') }
  let!(:alheio) { create(:character, user: create(:user), group: create(:group), name: 'Borin') }
  let!(:sessao) { create(:schedule, group: grupo, title: 'A Torre', dm_notes: 'O rei é o vilão.') }

  it 'o jogador lê a própria ficha com as próximas sessões, mas não a de outro' do
    ficha = described_class.new(jogador).executa('ficha_do_personagem', { 'personagem_id' => meu.id })
    expect(ficha[:nome]).to eq('Stivi')

    expect { described_class.new(jogador).executa('ficha_do_personagem', { 'personagem_id' => alheio.id }) }
      .to raise_error(described_class::NaoEncontrado)
    expect(described_class.new(jogador).executa('personagens', {})[:personagens].map { |p| p[:nome] }).to eq(['Stivi'])
  end

  it 'o jogador vê a sessão do grupo sem as notas do mestre; o mestre vê as notas e os personagens de todos' do
    vista = described_class.new(jogador).executa('sessoes', { 'sessao_id' => sessao.id })[:sessao]
    expect(vista[:titulo]).to eq('A Torre')
    expect(vista).not_to have_key(:notas_do_mestre)

    expect(described_class.new(mestre).executa('sessoes', { 'sessao_id' => sessao.id })[:sessao][:notas_do_mestre])
      .to include('vilão')
    expect(described_class.new(mestre).executa('personagens', { 'termo' => 'bor' })[:personagens].map { |p| p[:nome] })
      .to eq(['Borin'])
  end

  it 'a sessão de outro grupo não aparece para o jogador' do
    outra = create(:schedule, group: alheio.group, title: 'Mesa dos Outros')
    expect(described_class.new(jogador).executa('sessoes', {})[:sessoes].map { |s| s[:titulo] }).to eq(['A Torre'])
    expect { described_class.new(jogador).executa('sessoes', { 'sessao_id' => outra.id }) }
      .to raise_error(described_class::NaoEncontrado)
  end

  it 'a ficha traz o calculado da tela: os pontos de chi com o total, o gasto e o que resta' do
    monge = Klass.find_or_create_by!(api_index: 'monk') { |k| k.name = 'Monge'; k.hit_die = 8; k.subclass_level = 3 }
    ficha = create(:sheet, character: meu, current_level: 6)
    create(:sheet_klass, sheet: ficha, klass: monge, level: 6)
    create(:sheet_runtime_state, sheet: ficha, class_resources_used: { 'ki' => 2 }, conditions: ['envenenado'])

    calc = described_class.new(jogador).executa('ficha_do_personagem', { 'personagem_id' => meu.id })[:calculado]
    expect(calc[:recursos_de_classe][:ki]).to include(total: 6, used: 2, restante: 4)
    expect(calc[:estado_na_mesa][:conditions]).to eq(['envenenado'])
  end

  it 'o catálogo do jogo acha a subclasse da lista estendida pela classe e lê as características por nível' do
    monge = Klass.find_or_create_by!(api_index: 'monk') { |k| k.name = 'Monge'; k.hit_die = 8; k.subclass_level = 3 }
    create(:sub_klass, klass: monge, name: 'Caminho da Sombra', api_index: 'way-of-shadow',
                       levels_json: [{ level: 3, features: [{ name: 'Artes Sombrias', description: '<p>Gaste 2 de chi.</p>' }] }])

    achadas = described_class.new(jogador).executa('busca_no_catalogo', { 'tipo' => 'subclasse', 'termo' => 'monge' })
    expect(achadas.map { |r| r[:nome] }).to include('Caminho da Sombra')

    sub = described_class.new(jogador).executa('detalhe_do_catalogo', { 'tipo' => 'subclasse', 'id' => 'way-of-shadow' })
    expect(sub[:niveis].first[:caracteristicas].first).to eq(nome: 'Artes Sombrias', descricao: 'Gaste 2 de chi.')
  end

  describe 'o diário da campanha' do
    let(:outro_grupo) { alheio.group }

    it 'o jogador só PROPÕE; o confirmar grava onde tem personagem, preso à sessão em andamento e sem o "só do mestre"' do
      sessao.update!(status: 'in_progress')
      proposta = described_class.new(jogador).executa(
        'anota_na_campanha',
        { 'grupo_id' => grupo.id, 'titulo' => 'Senha do Thorik', 'texto' => 'A Vingança das Profundezas nos mandou.',
          'tipo' => 'missao', 'so_do_mestre' => true }
      )
      expect(CampaignNote.count).to eq(0)
      expect(proposta).to include(tipo: 'diario', resumo: include('Senha do Thorik'))

      gravada = described_class.new(jogador).confirma_diario(proposta[:proposta])[:gravada]
      nota = CampaignNote.find(gravada[:id])
      expect([nota.group_id, nota.kind, nota.visibility, nota.schedule_id]).to eq([grupo.id, 'quest', 'group', sessao.id])

      expect do
        described_class.new(jogador).executa('anota_na_campanha',
                                             { 'grupo_id' => outro_grupo.id, 'titulo' => 'x', 'texto' => 'y' })
      end.to raise_error(described_class::NaoEncontrado, /onde tem personagem/)
    end

    it 'lê UM grupo só: nada de outra campanha nem as notas privadas do mestre' do
      CampaignNote.create!(group: grupo, user: jogador, title: 'Elendrel', body: 'Tesoureiro do porto.')
      CampaignNote.create!(group: grupo, user: mestre, title: 'Segredo', body: 'Thorik mente.', visibility: :dm_only)
      CampaignNote.create!(group: outro_grupo, user: alheio.user, title: 'Outra mesa', body: 'Não misturar.')

      titulos = described_class.new(jogador).executa('notas_da_campanha', { 'grupo_id' => grupo.id })[:notas]
                               .map { |n| n[:titulo] }
      expect(titulos).to include('Elendrel')
      expect(titulos).not_to include('Segredo', 'Outra mesa')
      expect { described_class.new(jogador).executa('notas_da_campanha', { 'grupo_id' => outro_grupo.id }) }
        .to raise_error(described_class::NaoEncontrado)
    end

    it 'acrescenta à própria nota, mas não muda a de outro' do
      minha = CampaignNote.create!(group: grupo, user: jogador, title: 'Kurmar', body: 'O navio está num afluente.')
      dele = CampaignNote.create!(group: grupo, user: create(:user), title: 'Dele', body: 'x')
      proposta = described_class.new(jogador).executa('atualiza_nota', { 'nota_id' => minha.id, 'texto' => 'Talvez o Kruks.' })
      expect(minha.reload.body).to eq('O navio está num afluente.')
      described_class.new(jogador).confirma_diario(proposta[:proposta])
      expect(minha.reload.body).to eq("O navio está num afluente.\n\nTalvez o Kruks.")
      expect { described_class.new(jogador).executa('atualiza_nota', { 'nota_id' => dele.id, 'texto' => 'y' }) }
        .to raise_error(described_class::NaoEncontrado, /próprias/)
      forjada = { 'acao' => 'atualiza_nota', 'nota_id' => dele.id, 'texto' => 'y' }
      expect { described_class.new(jogador).confirma_diario(forjada) }
        .to raise_error(described_class::NaoEncontrado, /próprias/)
      expect(dele.reload.body).to eq('x')
    end
  end
end
