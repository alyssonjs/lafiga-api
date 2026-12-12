# frozen_string_literal: true

require 'rails_helper'

# A coleta manual e o crafting pessoal (L1.12; `sobrevivencia.md` §4.9, §4.10 e §4.12). As regras puras passam pelos casos
# do `config/mundo/coleta_casos.json` (os mesmos do front); o resto grava no bloco, no inventário e na agenda.
RSpec.describe Sobreviventes::Coleta do
  include ActiveSupport::Testing::TimeHelpers

  casos = JSON.parse(Rails.root.join('config/mundo/coleta_casos.json').read)
  so_simbolos = ->(h) { h.transform_keys(&:to_sym) }

  describe 'as regras (os casos do front)' do
    casos.fetch('forrageio').each do |caso|
      it "o forrageio: #{caso['nome']}" do
        expect(described_class.forrageio(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end

    casos.fetch('fabrica').each do |caso|
      it "a receita: #{caso['nome']}" do
        receita = described_class::RECEITAS.fetch(caso.dig('entrada', 'receita'))
        expect(described_class.fabrica(receita: receita, inventario: caso.dig('entrada', 'inventario'))).to eq(caso['esperado'])
      end
    end

    casos.fetch('carga').each do |caso|
      it "a carga: #{caso['nome']}" do
        e = caso['entrada']
        expect(described_class.carga_max_g(e['forca'])).to eq(caso.dig('esperado', 'carga_max_g'))
        expect(described_class.cabe?(**so_simbolos.call(e))).to eq(caso.dig('esperado', 'cabe'))
      end
    end

    casos.fetch('minutos').each do |caso|
      it "o tempo: #{caso['nome']}" do
        expect(described_class.minutos(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end

    casos.fetch('volta').each do |caso|
      it "a volta: #{caso['nome']}" do
        e = caso['entrada']
        expect(described_class.volta_em(e['coletavel'], minuto: e['minuto'])).to eq(caso['esperado'])
      end
    end

    casos.fetch('extracao').each do |caso|
      it "extração: #{caso['nome']}" do
        e = caso['entrada']
        if caso.dig('esperado', 'recusa')
          expect { described_class.extrai(**so_simbolos.call(e)) }.to raise_error(described_class::Recusa, caso.dig('esperado', 'recusa'))
        else
          expect(described_class.extrai(**so_simbolos.call(e))).to eq(caso['esperado'])
        end
      end
    end

    casos.fetch('cava').each do |caso|
      it "cava: #{caso['nome']}" do
        expect(described_class.cava(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end

    it 'toda zona do mapa tem abundância, e as receitas só usam itens do catálogo' do
      expect(described_class::ABUNDANCIA_POR_ZONA.keys).to match_array(MapaBloco::VOCABULARIO_DAS_GRADES.fetch('zona'))
      usados = described_class::RECEITAS.values.flat_map { |r| r.fetch('entra', {}).keys + Array(r['uma_de']).flat_map(&:keys) + [r['item']] }
      usados += described_class::COLETAVEIS.values.flat_map { |c| c.fetch('da', {}).keys } + %w[fruta raiz]
      expect(usados.uniq - described_class::ITENS.keys).to be_empty
      expect(described_class::COLETAVEIS.values.map { |c| c['ao_coletar'] }.uniq - described_class::AO_COLETAR).to be_empty
    end
  end

  describe Sobreviventes::CatalogoDaColeta do
    it 'semeia os itens (fora do VTT) e as 30 receitas pessoais; semear de novo não duplica' do
      described_class.semeia!
      ids = CraftingRecipeIngredient.joins(:crafting_recipe).merge(CraftingRecipe.pessoais).pluck(:id).sort
      described_class.semeia!

      expect(Item.where(category: 'sobrevivencia').count).to eq(71)
      expect(CraftingRecipe.pessoais.count).to eq(30)
      expect(CraftingRecipeIngredient.joins(:crafting_recipe).merge(CraftingRecipe.pessoais).pluck(:id).sort).to eq(ids)
      expect(Item.find_by(api_index: 'pedra').weight_kg).to eq(BigDecimal('1'))
      fogueira = CraftingRecipe.pessoais.joins(:result_item).find_by(items: { api_index: 'fogueira-montada' })
      expect(fogueira).to have_attributes(craft: 'sobrevivencia', estacao: 'nenhuma', tempo_s: 20)
      expect(described_class.como_regra(fogueira)).to eq(Sobreviventes::Coleta::RECEITAS['fogueira-montada'].merge('estacao' => 'nenhuma'))
    end

    it 'o garante! semeia só o que falta' do
      expect(described_class.completo?).to be(false)
      described_class.garante!
      expect(described_class.completo?).to be(true)
    end
  end

  describe Sobreviventes::ColetaNoMundo do
    # o meio-dia do dia 1, no fator 40
    let(:inicio) { Time.utc(2026, 10, 9, 12) }
    let(:group)  { create(:group) }
    let!(:mundo) { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40) }
    let(:vila)   { create(:vila, group: group) }
    let!(:ana)   { create(:sobrevivente, vila: vila, nome: 'Ana') } # SAB 13 (+1), Sobrevivência
    let(:mapa)   { create(:battle_map, :vila, group: group) }
    let!(:bloco) { create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0) } # a zona 0 = a moldura (quase nada)

    let(:fila) { [] }
    before do
      Sobreviventes::CatalogoDaColeta.semeia!
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
        fila.empty? ? original.call(lados) : fila.shift
      end
    end

    def poe(coletavel, col: 3, lin: 4)
      described_class.poe!(mapa, col: col, lin: lin, coletavel: coletavel)[:objeto]
    end

    # a zona da célula (col, lin) do bloco 0,0 pelo nome
    def zona!(nome, col: 3, lin: 4)
      grades = bloco.reload.terreno.deep_dup
      bytes = Base64.strict_decode64(grades['grades']['zona']).bytes
      bytes[lin * bloco.colunas + col] = MapaBloco::VOCABULARIO_DAS_GRADES['zona'].index(nome)
      grades['grades']['zona'] = Base64.strict_encode64(bytes.pack('C*'))
      bloco.update!(terreno: grades)
    end

    def coleta(objeto, minuto: 800)
      described_class.coleta!(ana, mapa: mapa, bc: 0, bl: 0, objeto_id: objeto['id'], minuto: minuto, mundo: mundo)
    end

    def avanca_ate(minuto)
      travel_to(inicio + (((minuto - 720) * 3) / 2).seconds) { Mundo::Avanca.call(mundo, agora: Time.current) }
    end

    it 'os galhos somem do bloco (a versão sobe), os 3 gravetos entram e a volta fica na agenda' do
      galhos = poe('galhos_no_chao')
      versao = bloco.reload.versao
      feito = coleta(galhos)

      expect(feito[:coleta]).to include(ganhou: { 'graveto' => 3 }, teste: nil, ao_coletar: 'some', volta_em: 800 + 1440)
      expect(bloco.reload.objetos).to be_empty
      expect(bloco.versao).to eq(versao + 1)
      expect(Sobreviventes::Inventario.quantidades(ana)).to eq('graveto' => 3)
      evento = mundo.eventos.find_by(tipo: 'regenera')
      expect(evento).to have_attributes(minuto: 2240)
      expect(evento.dados).to include('modo' => 'some', 'objeto' => galhos)
      expect { coleta(galhos) }.to raise_error(described_class::Recusa, 'não há o que coletar aqui')
    end

    it 'a volta: os galhos voltam ao bloco no minuto marcado, uma vez só' do
      galhos = poe('galhos_no_chao')
      coleta(galhos)
      avanca_ate(2238)
      expect(bloco.reload.objetos).to be_empty

      avanca_ate(2240)
      expect(bloco.reload.objetos).to eq([galhos])
      expect(mundo.eventos.find_by(tipo: 'regenera').resultado).to include('volta' => 'voltou')
      expect(described_class.devolve!(mapa_id: mapa.id, bc: 0, bl: 0, objeto: galhos, modo: 'some', colhido_em: 800))
        .to eq(:ja_estava)
    end

    it 'o arbusto de frutas: o forrageio pela zona (a mata, CD 10) e o arbusto fica colhido até voltar' do
      zona!('mata')
      arbusto = poe('arbusto_de_frutas')
      fila.push(9, 5) # d20 9 + SAB 1 + 2 = 12 ≥ 10; 1d6 5 + 1 = 6 porções
      feito = coleta(arbusto)

      expect(feito[:coleta][:teste]).to include('zona' => 'mata', 'cd' => 10, 'natural' => 9, 'total' => 12,
                                                'sucesso' => true, 'd6' => 5, 'porcoes' => 6)
      expect(Sobreviventes::Inventario.quantidades(ana)).to eq('fruta' => 3, 'raiz' => 3)
      expect(bloco.reload.objetos.first).to include('colhido_em' => 800, 'volta_em' => 800 + 4320)
      expect { coleta(arbusto, minuto: 801) }.to raise_error(described_class::Recusa, /já foi colhido/)

      described_class.devolve!(mapa_id: mapa.id, bc: 0, bl: 0, objeto: arbusto, modo: 'colhido', colhido_em: 800)
      expect(bloco.reload.objetos).to eq([arbusto])
    end

    it 'o Forasteiro (o Andarilho, §4.4) forrageia com vantagem: 2d20, fica o maior; os outros rolam 1d20' do
      zona!('mata')
      fila.push(2, 9, 5) # 2d20: 2 e 9, fica o 9; 9 + SAB 1 + 2 = 12 ≥ 10
      ana.update_columns(antecedente: 'outlander')
      teste = coleta(poe('arbusto_de_frutas'))[:coleta][:teste]
      expect(teste).to include('vantagem' => 'vantagem', 'natural' => 9, 'total' => 12, 'sucesso' => true, 'd6' => 5)

      ana.update_columns(antecedente: 'sage')
      fila.push(2, 9)
      outro = coleta(poe('arbusto_de_frutas', col: 5))[:coleta][:teste]
      expect(outro).to include('vantagem' => 'normal', 'natural' => 2, 'sucesso' => false)
    end

    it 'o forrageio que falha também deixa o arbusto colhido (não se tenta em laço)' do
      arbusto = poe('arbusto_de_frutas') # a moldura: CD 20
      fila.push(10)
      feito = coleta(arbusto)
      expect(feito[:coleta][:teste]).to include('cd' => 20, 'sucesso' => false, 'porcoes' => 0, 'd6' => nil)
      expect(feito[:coleta][:ganhou]).to eq({})
      expect(bloco.reload.objetos.first['colhido_em']).to eq(800)
    end

    it 'o dado fixo (a fonte hmac pela chave da coleta) dá o mesmo forrageio' do
      zona!('planicie')
      arbusto = poe('arbusto_de_frutas')
      sem_id = ->(c) { c.merge(teste: c[:teste].except('rolagem_id')) }
      primeira = nil
      ActiveRecord::Base.transaction(requires_new: true) do
        primeira = sem_id.call(coleta(arbusto)[:coleta])
        raise ActiveRecord::Rollback
      end
      expect(bloco.reload.objetos.first).not_to have_key('colhido_em')

      expect(sem_id.call(coleta(arbusto)[:coleta])).to eq(primeira)
    end

    it 'acima da carga não se pega: nada muda' do
      ana.update_column(:atributos, ana.atributos.merge('str' => 1)) # 7 kg
      ana.itens.create!(item: Item.find_by(api_index: 'pedra'), quantidade: 6)
      pedras = poe('pedras_soltas')
      expect { coleta(pedras) }.to raise_error(described_class::Recusa, 'acima da carga')
      expect(bloco.reload.objetos).to eq([pedras])
      expect(mundo.eventos.where(tipo: 'regenera')).to be_empty
    end

    it 'fabricar gasta agora e entrega pela agenda: pedra + pedra → lasca → lança' do
      ana.itens.create!(item: Item.find_by(api_index: 'pedra'), quantidade: 2)
      ana.itens.create!(item: Item.find_by(api_index: 'graveto'), quantidade: 1)
      ana.itens.create!(item: Item.find_by(api_index: 'fibra'), quantidade: 1)

      lasca = described_class.fabrica!(ana, api_index: 'lasca-de-pedra', minuto: 800, mundo: mundo)
      expect(lasca).to eq(receita: 'lasca-de-pedra', gastou: { 'pedra' => 2 }, desde: 800, pronto_em: 807)
      expect(Sobreviventes::Inventario.quantidades(ana)).to eq('graveto' => 1, 'fibra' => 1)
      expect(described_class.fabricando(ana, mundo)).to eq(receita: 'lasca-de-pedra', desde: 800, pronto_em: 807)
      expect { described_class.fabrica!(ana, api_index: 'corda-de-fibra', minuto: 801, mundo: mundo) }
        .to raise_error(described_class::Recusa, 'já está fabricando')

      avanca_ate(808)
      expect(Sobreviventes::Inventario.quantidades(ana)).to include('lasca-de-pedra' => 1)
      expect(described_class.fabricando(ana, mundo)).to be_nil

      described_class.fabrica!(ana, api_index: 'lanca-de-pedra', minuto: 808, mundo: mundo)
      avanca_ate(822) # 20 s → 14 min
      expect(Sobreviventes::Inventario.quantidades(ana)).to eq('lanca-de-pedra' => 1)
    end

    it 'fabricar sem os ingredientes diz o que falta; a receita do VTT não é pessoal' do
      expect { described_class.fabrica!(ana, api_index: 'corda-de-fibra', minuto: 800, mundo: mundo) }
        .to raise_error(described_class::Recusa, 'falta 5 fibra')
      expect { described_class.fabrica!(ana, api_index: 'pocao-qualquer', minuto: 800, mundo: mundo) }
        .to raise_error(described_class::Recusa, 'receita desconhecida')
    end

    it 'a água: beber e encher o cantil só no riacho; o cantil cheio, bebido, volta a ser o vazio' do
      grades = bloco.terreno.deep_dup
      bytes = Base64.strict_decode64(grades['grades']['agua']).bytes
      bytes[4 * bloco.colunas + 3] = MapaBloco::VOCABULARIO_DAS_GRADES['agua'].index('riacho')
      grades['grades']['agua'] = Base64.strict_encode64(bytes.pack('C*'))
      bloco.update!(terreno: grades)

      expect { described_class.agua!(ana, mapa: mapa, col: 2, lin: 4, acao: 'beber') }
        .to raise_error(described_class::Recusa, 'não há água aqui')
      expect(described_class.agua!(ana, mapa: mapa, col: 3, lin: 4, acao: 'beber')).to include(ml: 500, agua: 'riacho')
      expect(ana.reload.agua_ml_hoje).to eq(500)
      expect { described_class.agua!(ana, mapa: mapa, col: 3, lin: 4, acao: 'encher') }
        .to raise_error(described_class::Recusa, /cantil vazio/)

      ana.itens.create!(item: Item.find_by(api_index: 'cantil-de-casca'), quantidade: 1)
      described_class.agua!(ana, mapa: mapa, col: 3, lin: 4, acao: 'encher')
      expect(Sobreviventes::Inventario.quantidades(ana)).to eq('cantil-de-casca-cheio' => 1)
    end
  end
end
