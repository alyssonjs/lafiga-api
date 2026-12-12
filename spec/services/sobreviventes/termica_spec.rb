# frozen_string_literal: true

require 'rails_helper'

# A faixa térmica, a fogueira e o abrigo, só a conta (L1.13; `sobrevivencia.md` §4.5, §4.10, §4.11, §4.13 e §11). Os
# casos de `config/mundo/termica_casos.json` são os mesmos do front (`front-lafiga/src/jogo/regras/termica.bdd.test.ts`).
RSpec.describe Sobreviventes::Termica do
  casos = JSON.parse(Rails.root.join('config/mundo/termica_casos.json').read)
  so_simbolos = ->(h) { h.transform_keys(&:to_sym) }

  it 'a cópia da faixa_termica nos casos é a da ficha de Argoba' do
    expect(described_class.tabela).to eq(casos.fetch('faixa_termica'))
  end

  it 'a peça de cada kit; o que vai SOBRE outra peça não é peça' do
    expect(described_class.peca_do_kit('fogueira-montada')).to eq('fogueira_apagada')
    expect(described_class.peca_do_kit('alpendre-de-galhos')).to eq('alpendre')
    expect(described_class.peca_do_kit('coifa-de-gravetos')).to be_nil
    expect(described_class::SOBRE).to eq('coifa-de-gravetos' => 'fogueira_apagada', 'cama-de-folhas' => 'alpendre')
  end

  casos.fetch('base').each do |caso|
    it "a base: #{caso['nome']}" do
      e = caso['entrada']
      expect(described_class.base(estacao: e['estacao'], minuto_do_dia: e['minuto_do_dia'], tabela: casos['faixa_termica']))
        .to eq(caso['esperado'])
    end
  end

  casos.fetch('faixa').each do |caso|
    it "a faixa: #{caso['nome']}" do
      expect(described_class.faixa(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
    end
  end

  casos.fetch('luz_plena').each do |caso|
    it "a luz plena: #{caso['nome']}" do
      expect(described_class.na_luz_plena?(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
    end
  end

  casos.fetch('restante').each do |caso|
    it "o combustível: #{caso['nome']}" do
      expect(described_class.restante(caso.dig('entrada', 'fogueira'), caso.dig('entrada', 'minuto'))).to eq(caso['esperado'])
    end
  end

  casos.fetch('acesa').each do |caso|
    it "acesa: #{caso['nome']}" do
      expect(described_class.acesa?(caso.dig('entrada', 'fogueira'), caso.dig('entrada', 'minuto'))).to eq(caso['esperado'])
    end
  end

  casos.fetch('alimenta').each do |caso|
    it "alimentar: #{caso['nome']}" do
      expect(described_class.alimenta(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
    end
  end

  casos.fetch('cd_para_acender').each do |caso|
    it "a CD: #{caso['nome']}" do
      expect(described_class.cd_para_acender(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
    end
  end

  casos.fetch('molhada').each do |caso|
    it "a lenha molhada: #{caso['nome']}" do
      e = caso['entrada']
      expect(described_class.molhada?(e['fogueira'], chuva: e['chuva'], minuto: e['minuto'])).to eq(caso['esperado'])
    end
  end

  casos.fetch('recusa_de_acender').each do |caso|
    it "acender: #{caso['nome']}" do
      e = caso['entrada']
      # sem `tem_lasca` no caso, a lasca está no inventário (os casos de antes da DD-114)
      recusa = described_class.recusa_de_acender(e['fogueira'], chuva: e['chuva'], minuto: e['minuto'],
                                                 tem_lasca: e.fetch('tem_lasca', true))
      expect(recusa).to eq(caso['esperado'])
    end
  end

  casos.fetch('molhado').each do |caso|
    it "o molhado: #{caso['nome']}" do
      expect(described_class.molhado?(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
    end
  end

  casos.fetch('seca').each do |caso|
    it "secar: #{caso['nome']}" do
      expect(described_class.seca(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
    end
  end

  casos.fetch('tentativa').each do |caso|
    it "a tentativa: #{caso['nome']}" do
      fator = caso.dig('entrada', 'fator')
      expect(described_class.minutos_da_tentativa(fator)).to eq(caso.dig('esperado', 'minutos'))
      Array(caso.dig('entrada', 'minutos')).zip(Array(caso.dig('esperado', 'janelas'))).each do |minuto, janela|
        expect(described_class.tentativa(minuto: minuto, fator: fator)).to eq(janela)
      end
    end
  end

  casos.fetch('descanso').each do |caso|
    it "o descanso: #{caso['nome']}" do
      e = caso['entrada']
      esperado = caso['esperado']
      if esperado.key?('amostras')
        expect(described_class.amostras_do_descanso(deitado_em: e['deitado_em'], fim: e['fim'])).to eq(esperado['amostras'])
      elsif esperado.key?('pior')
        expect(described_class.pior(e['faixas'])).to eq(esperado['pior'])
      else
        expect(described_class.frio_no_descanso(faixa: e['faixa'], sucesso: e['sucesso'])).to eq(esperado['frio'])
      end
    end
  end

  casos.fetch('por_do_sol').each do |caso|
    it "o pôr do sol: #{caso['nome']}" do
      expect(described_class.aviso_do_por_do_sol(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
    end
  end

  describe 'a fogueira acesa e apagada' do
    it 'acender guarda o fim; apagar devolve o que restava' do
      acesa = described_class.acendida({ 'acesa' => false, 'combustivel_min' => 180, 'molhada_ate' => 50 }, 100)
      expect(acesa).to eq('acesa' => true, 'desde' => 100, 'combustivel_min' => 180, 'apaga_em' => 280)
      expect(described_class.apagada(acesa, 160)).to eq('acesa' => false, 'combustivel_min' => 120)
    end
  end

  describe 'o clima' do
    it 'a chuva só vale de desde até antes de ate' do
      clima = { 'chuva' => 'forte', 'vento_forte' => true, 'desde' => 100, 'ate' => 200 }
      expect([99, 100, 199, 200].map { |m| described_class.chuva(clima, m) }).to eq(%w[nenhuma forte forte nenhuma])
      expect([99, 150, 200].map { |m| described_class.vento_forte?(clima, m) }).to eq([false, true, false])
      expect(described_class.chuva({}, 10)).to eq('nenhuma')
      expect(described_class.chuva(nil, 10)).to eq('nenhuma')
    end
  end

  it 'pior recusa a faixa que não existe' do
    expect { described_class.pior(%w[fria morna]) }.to raise_error(ArgumentError)
  end
end
