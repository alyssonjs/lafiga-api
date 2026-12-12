# frozen_string_literal: true

require 'rails_helper'

# O COLETÁVEL no bloco (L1.12): o tipo de objeto do servidor (o vocabulário de `config/mundo/coleta.json`), o colhido
# pelos minutos, a leitura das grades por célula e o aviso `bloco_mudou` depois do commit de quem grava numa transação
# maior.
RSpec.describe MapaBloco, type: :model do
  let(:mapa)  { create(:battle_map, :vila) }
  let(:bloco) { build(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0) }

  def coletavel(**extra)
    { 'id' => 'c1', 'tipo' => 'coletavel', 'coletavel' => 'galhos_no_chao', 'col' => 3, 'lin' => 4 }.merge(extra.stringify_keys)
  end

  it 'aceita o coletável do vocabulário, com o colhido em minutos' do
    bloco.objetos = [coletavel, coletavel(id: 'c2', coletavel: 'arbusto', colhido_em: 800, volta_em: 3680)]
    expect(bloco).to be_valid
  end

  it 'recusa o coletável fora do vocabulário, o colhido que não é minuto e o pé noutro bloco' do
    bloco.objetos = [coletavel(coletavel: 'cogumelo')]
    expect(bloco).not_to be_valid
    expect(bloco.errors[:objetos].first).to include('coletavel fora do vocabulário')

    bloco.objetos = [coletavel(colhido_em: 'ontem')]
    expect(bloco).not_to be_valid

    bloco.objetos = [coletavel(col: 45)]
    expect(bloco).not_to be_valid
    expect(bloco.errors[:objetos].first).to include('é do bloco 1,0')
  end

  it 'o vocabulário dos blocos que o front confere não muda: o coletável e a peça (L1.13) são só do servidor' do
    expect(MapaBloco::FORMATO['tipos_de_objeto']).not_to include('coletavel', 'peca')
    expect(MapaBloco::TIPOS).to eq(MapaBloco::FORMATO['tipos_de_objeto'] + %w[coletavel peca])
  end

  it 'lê a grade de uma célula pelo nome' do
    bloco.save!
    expect(bloco.na_grade('zona', 3, 4)).to eq('moldura')
    expect(bloco.na_grade('agua', 3, 4)).to eq('seco')
    expect(bloco.tem_a_celula?(39, 39)).to be(true)
    expect(bloco.tem_a_celula?(40, 0)).to be(false)
  end

  it 'avisa o bloco_mudou depois do commit, uma vez, quando marcado' do
    bloco.save!
    expect do
      MapaBloco.transaction do
        bloco.objetos = [coletavel]
        bloco.versao += 1
        bloco.avisa_depois_do_commit!
        bloco.save!
      end
    end.to have_broadcasted_to(MapChannel.stream_name(mapa))
      .with(hash_including(event: 'bloco_mudou', payload: { bc: 0, bl: 0, versao: 2 })).once

    expect { bloco.update!(objetos: []) }.not_to have_broadcasted_to(MapChannel.stream_name(mapa))
  end
end
