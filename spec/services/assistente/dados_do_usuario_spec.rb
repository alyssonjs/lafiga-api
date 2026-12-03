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
end
