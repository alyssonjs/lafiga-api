# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Assistente::AparenciaLpc do
  it 'monta o avatar do aliado pelo LPC, com o corpo da raça e o padrão no que fugir da lista' do
    custom, avisos = described_class.do_aliado(
      { 'genero' => 'feminine', 'pele' => 'olive', 'cabelo' => 'lpc:hair_braid', 'cor_do_cabelo' => 'red',
        'expressao' => 'lpc:face_happy', 'olhos' => 'roxo-neon', 'cores_da_roupa' => { 'primaria' => '#2a4d3c' } },
      'high-elf'
    )
    expect(custom).to include('gender' => 'feminine', 'earType' => 'elf')
    expect(custom['lpc']).to include('v' => 1, 'pele' => 'olive', 'cabelo' => 'lpc:hair_braid', 'corDoCabelo' => 'red',
                                     'expressao' => 'lpc:face_happy', 'olhos' => 'brown', 'conjunto' => 'classe')
    expect(custom['outfitColors']['primary']).to eq('#2A4D3C')
    expect(avisos.join).to include('olhos')
  end

  it 'aceita só modelos de monstro que têm sprite' do
    expect(described_class.do_monstro('modelo' => 'Goblin')).to eq(['goblin', []])
    modelo, avisos = described_class.do_monstro('modelo' => 'dragao-arco-iris')
    expect(modelo).to be_nil
    expect(avisos).not_to be_empty
  end

  it 'as notas do NPC abrem com o [modelo] (como o front acha o sprite)' do
    svc = Assistente::ConfirmaCriacao.allocate
    expect(svc.send(:notas, { 'modelo' => 'goblin', 'tracos' => [{ 'nome' => 'Ágil', 'descricao' => 'foge' }] }, []))
      .to eq('[goblin] Ágil: foge')
  end
end
