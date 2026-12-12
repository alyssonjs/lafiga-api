# frozen_string_literal: true

require 'rails_helper'

# O livro de espaços único do sobrevivente (doc 52 C6.2a): o teto vem da ficha (aqui, simulado); o gasto mora no sobrevivente.
RSpec.describe Sobreviventes::LivroDeEspacos do
  let(:sobrevivente) { create(:sobrevivente) }
  let(:sheet) { create(:sheet) }
  let(:livro) { described_class }

  before do
    allow(SpellRules).to receive(:standard_slot_table).and_return(Hash.new(0).merge('1' => 2, '2' => 1, '3' => 1))
    allow(SpellRules).to receive(:pact_magic).and_return({ level: 2, slots: 1 })
  end

  it 'gasta até acabar e então recusa; sem total, recusa também' do
    2.times { livro.gasta!(sobrevivente, sheet: sheet, circulo: 1) }
    expect { livro.gasta!(sobrevivente, sheet: sheet, circulo: 1) }.to raise_error(Sobreviventes::Caca::Recusa, 'sem espaço de 1º círculo')
    expect { livro.gasta!(sobrevivente, sheet: sheet, circulo: 4) }.to raise_error(Sobreviventes::Caca::Recusa, /não tem espaço de 4º/)
    expect(livro.estado(sobrevivente.reload, sheet)[:espacos].first).to eq(circulo: 1, total: 2, gastos: 2)
  end

  it 'a chave deixa um recibo: repetida não gasta de novo' do
    2.times { livro.gasta!(sobrevivente, sheet: sheet, circulo: 1, chave: 'a') }
    expect(livro.estado(sobrevivente.reload, sheet)[:espacos].first[:gastos]).to eq(1)
    expect(sobrevivente.tutorial.dig('magias', 'recibos', 'a', 'c')).to eq('1')
  end

  it 'guarda só os 20 recibos mais recentes' do
    allow(SpellRules).to receive(:standard_slot_table).and_return(Hash.new(0).merge('1' => 30))
    25.times { |i| livro.gasta!(sobrevivente, sheet: sheet, circulo: 1, chave: "k#{i}") }
    recibos = sobrevivente.reload.tutorial.dig('magias', 'recibos')
    expect(recibos.size).to eq(20)
    expect(recibos.keys).to include('k24', 'k5')
    expect(recibos.keys).not_to include('k4', 'k0')
  end

  it 'chave com mais de 64 caracteres é recusada' do
    expect { livro.gasta!(sobrevivente, sheet: sheet, circulo: 1, chave: 'x' * 65) }.to raise_error(Sobreviventes::Caca::Recusa, /chave/)
  end

  it 'devolve exige o recibo: devolve o espaço dele e apaga o recibo; sem recibo, recusa' do
    livro.gasta!(sobrevivente, sheet: sheet, circulo: 2, chave: 'g1')
    expect { livro.devolve!(sobrevivente, chave: 'nunca') }.to raise_error(Sobreviventes::Caca::Recusa, 'esse gasto não existe')
    livro.devolve!(sobrevivente, chave: 'g1')
    expect(sobrevivente.reload.tutorial.dig('magias', 'gastos').to_h['2'].to_i).to eq(0)
    expect(sobrevivente.tutorial.dig('magias', 'recibos')).to be_nil
    expect { livro.devolve!(sobrevivente, chave: 'g1') }.to raise_error(Sobreviventes::Caca::Recusa, 'esse gasto não existe')
  end

  it 'o descanso longo apaga os recibos' do
    livro.gasta!(sobrevivente, sheet: sheet, circulo: 1, chave: 'a')
    Sobreviventes::MagiaDaCaca.recarga_do_descanso!(sobrevivente.reload)
    expect(sobrevivente.reload.tutorial.dig('magias', 'recibos')).to be_nil
  end

  describe 'sem ficha: o teto pela classe' do
    before { allow(SpellRules).to receive(:standard_slot_table).and_call_original }

    it 'o Mago do nível 1 tem 2 espaços de 1º; Guerreiro e Patrulheiro, nenhum' do
      mago = create(:sobrevivente, classe: 'wizard')
      expect(livro.estado(mago, nil)[:espacos]).to eq([{ circulo: 1, total: 2, gastos: 0 }])
      livro.gasta!(mago, sheet: nil, circulo: 1)
      expect(livro.estado(mago.reload, nil)[:espacos].first[:gastos]).to eq(1)
      %w[fighter ranger].each do |c|
        outro = create(:sobrevivente, classe: c)
        expect(livro.estado(outro, nil)[:espacos]).to eq([])
        expect { livro.gasta!(outro, sheet: nil, circulo: 1) }.to raise_error(Sobreviventes::Caca::Recusa, /não tem espaço/)
      end
    end

    it 'a Recuperação Arcana usa o nível de Mago da classe (nível 1: teto 1)' do
      mago = create(:sobrevivente, classe: 'wizard')
      2.times { livro.gasta!(mago, sheet: nil, circulo: 1) }
      expect { livro.recuperacao_arcana!(mago, sheet: nil, circulos: [1, 1]) }.to raise_error(Sobreviventes::Caca::Recusa, /passa de 1/)
      expect(livro.recuperacao_arcana!(mago, sheet: nil, circulos: [1])[:espacos].first[:gastos]).to eq(1)
    end
  end

  it 'o pacto confere o círculo e zera no descanso curto; o resto fica' do
    expect { livro.gasta!(sobrevivente, sheet: sheet, circulo: 3, pacto: true) }.to raise_error(Sobreviventes::Caca::Recusa, /pacto é de 2º/)
    livro.gasta!(sobrevivente, sheet: sheet, circulo: 2, pacto: true)
    livro.gasta!(sobrevivente, sheet: sheet, circulo: 1)
    livro.descanso_curto!(sobrevivente)
    estado = livro.estado(sobrevivente.reload, sheet)
    expect(estado[:pacto]).to eq(circulo: 2, total: 1, gastos: 0)
    expect(estado[:espacos].first[:gastos]).to eq(1)
  end

  describe 'Recuperação Arcana' do
    before { allow(livro).to receive(:nivel_de_mago).and_return(4) } # teto: 2

    it 'recupera dentro do teto, uma vez só, e o descanso longo devolve' do
      livro.gasta!(sobrevivente, sheet: sheet, circulo: 1)
      livro.gasta!(sobrevivente, sheet: sheet, circulo: 2)
      estado = livro.recuperacao_arcana!(sobrevivente, sheet: sheet, circulos: [2])
      expect(estado[:recuperacao_arcana_usada]).to be(true)
      expect(estado[:espacos].find { |e| e[:circulo] == 2 }[:gastos]).to eq(0)
      expect { livro.recuperacao_arcana!(sobrevivente, sheet: sheet, circulos: [1]) }.to raise_error(Sobreviventes::Caca::Recusa, /já foi usada/)
      Sobreviventes::MagiaDaCaca.recarga_do_descanso!(sobrevivente.reload)
      expect(livro.estado(sobrevivente.reload, sheet)[:recuperacao_arcana_usada]).to be(false)
    end

    it 'recusa passar do teto e círculo 6+' do
      expect { livro.recuperacao_arcana!(sobrevivente, sheet: sheet, circulos: [2, 1]) }.to raise_error(Sobreviventes::Caca::Recusa, /passa de 2/)
      expect { livro.recuperacao_arcana!(sobrevivente, sheet: sheet, circulos: [6]) }.to raise_error(Sobreviventes::Caca::Recusa, /6º/)
    end
  end

  describe 'cria! (a Fonte de Magia)' do
    it 'baixa o gasto do círculo quando há espaço gasto' do
      livro.gasta!(sobrevivente, sheet: sheet, circulo: 1)
      livro.cria!(sobrevivente.reload, sheet: sheet, circulo: 1)
      expect(livro.estado(sobrevivente.reload, sheet)[:espacos].first).to eq(circulo: 1, total: 2, gastos: 0)
      expect(sobrevivente.tutorial.dig('magias', 'extras')).to be_nil
    end

    it 'sem gasto vira um extra (total + 1) que o descanso longo zera' do
      livro.cria!(sobrevivente, sheet: sheet, circulo: 2)
      expect(livro.estado(sobrevivente.reload, sheet)[:espacos].find { |e| e[:circulo] == 2 }).to eq(circulo: 2, total: 2, gastos: 0)
      expect { livro.cria!(sobrevivente, sheet: sheet, circulo: 4) }.to raise_error(Sobreviventes::Caca::Recusa, /não tem espaço de 4º/)
      Sobreviventes::MagiaDaCaca.recarga_do_descanso!(sobrevivente.reload)
      expect(livro.estado(sobrevivente.reload, sheet)[:espacos].find { |e| e[:circulo] == 2 }[:total]).to eq(1)
    end

    it 'a mesma chave não cria de novo' do
      2.times { livro.cria!(sobrevivente.reload, sheet: sheet, circulo: 3, chave: 'c1') }
      expect(livro.estado(sobrevivente.reload, sheet)[:espacos].find { |e| e[:circulo] == 3 }[:total]).to eq(2)
      expect { livro.devolve!(sobrevivente, chave: 'c1') }.to raise_error(Sobreviventes::Caca::Recusa, /não existe/)
    end
  end
end
