# frozen_string_literal: true

require 'rails_helper'

# As ferramentas e a bancada (DD-186): a bancada se coloca e é a estação das receitas `bancada`; o machado corta a árvore, a
# picareta quebra a pedra e a pá cava a terra e a areia. Sem a ferramenta no inventário, a recusa.
RSpec.describe Sobreviventes::ColetaNoMundo, 'as ferramentas e a bancada' do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 9, 12) }
  let(:group)  { create(:group) }
  let!(:mundo) { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40) }
  let(:vila)   { create(:vila, group: group) }
  let!(:ana)   { create(:sobrevivente, vila: vila, nome: 'Ana') } # FOR 15 (+2), Atletismo: vantagem com a ferramenta
  let(:mapa)   { create(:battle_map, :vila, group: group) }
  let!(:bloco) { create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0) }

  let(:fila) { [] }
  before do
    Sobreviventes::CatalogoDaColeta.semeia!
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
      fila.empty? ? original.call(lados) : fila.shift
    end
  end

  def poe_objetos!(*objetos)
    bloco.update!(objetos: objetos)
  end

  def coleta(id, minuto: 800)
    described_class.coleta!(ana, mapa: mapa, bc: 0, bl: 0, objeto_id: id, minuto: minuto, mundo: mundo)
  end

  def com(*itens)
    Sobreviventes::Inventario.adiciona!(ana, itens.to_h { |i| [i, 1] })
  end

  describe 'a bancada' do
    it 'se coloca (só pegada, sem lugares) e é a estação: longe recusa, perto fabrica' do
      com('bancada-de-trabalho')
      feito = Sobreviventes::Acampamento.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'bancada-de-trabalho', minuto: 800)
      expect(feito[:peca]).to include('id' => 'peca-bancada-5-5', 'peca' => 'bancada', 'colunas' => 2, 'linhas' => 1)
      expect(feito[:peca].keys).not_to include('lugares', 'faixas', 'camas', 'acesa')

      Sobreviventes::Inventario.adiciona!(ana, 'graveto' => 1, 'lasca-de-pedra' => 1, 'corda-de-fibra' => 1)
      fabrica = ->(col, lin) { described_class.fabrica!(ana, api_index: 'machado-de-pedra', minuto: 800, mundo: mundo, mapa: mapa, col: col, lin: lin) }
      expect { fabrica.call(12, 5) }.to raise_error(described_class::Recusa, 'precisa da bancada perto')
      expect { described_class.fabrica!(ana, api_index: 'machado-de-pedra', minuto: 800, mundo: mundo) }
        .to raise_error(described_class::Recusa, 'precisa da bancada perto')

      # a 2 células da ponta da pegada (a 2ª coluna, 6) vale
      expect(fabrica.call(8, 5)).to include(receita: 'machado-de-pedra', gastou: { 'corda-de-fibra' => 1, 'graveto' => 1, 'lasca-de-pedra' => 1 })
    end
  end

  describe 'cortar e quebrar' do
    let(:pinheiro) { { 'id' => 'arvore-3-4', 'col' => 3, 'lin' => 4, 'tipo' => 'arvore', 'especie' => 'pinheiro' } }
    let(:anciao)   { { 'id' => 'arvore-6-4', 'col' => 6, 'lin' => 4, 'tipo' => 'arvore', 'especie' => 'anciao' } }
    let(:rocha)    { { 'id' => 'pedra-1-1', 'col' => 1, 'lin' => 1, 'tipo' => 'pedra', 'porte' => 'grande' } }

    it 'sem machado recusa; com ele dá a lenha (vantagem pela perícia), fica colhido e volta pela agenda' do
      poe_objetos!(pinheiro, anciao)
      expect { coleta('arvore-3-4') }.to raise_error(described_class::Recusa, 'precisa de machado')

      com('machado-de-pedra')
      fila.push(9, 4) # 2d20: fica o 9; 9 + FOR 2 + 2 = 13 ≥ 10 → o máximo (5)
      feito = coleta('arvore-3-4')
      expect(feito[:coleta]).to include(coletavel: 'arvore', ganhou: { 'lenha' => 5 }, ao_coletar: 'colhido', volta_em: 800 + 7200)
      expect(feito[:coleta][:teste]).to include('cd' => 10, 'natural' => 9, 'total' => 13, 'sucesso' => true, 'vantagem' => 'vantagem')
      expect(Sobreviventes::Inventario.quantidades(ana)).to eq('machado-de-pedra' => 1, 'lenha' => 5)
      expect(bloco.reload.objetos.find { |o| o['id'] == 'arvore-3-4' }).to include('colhido_em' => 800, 'volta_em' => 8000)
      expect(mundo.eventos.find_by(tipo: 'regenera').dados).to include('modo' => 'colhido', 'colhido_em' => 800)
      expect { coleta('arvore-3-4', minuto: 801) }.to raise_error(described_class::Recusa, /já foi colhido/)
      expect { coleta('arvore-6-4') }.to raise_error(described_class::Recusa, 'a anciã não se corta')

      described_class.devolve!(mapa_id: mapa.id, bc: 0, bl: 0, objeto: pinheiro, modo: 'colhido', colhido_em: 800)
      expect(bloco.reload.objetos.find { |o| o['id'] == 'arvore-3-4' }).to eq(pinheiro)
    end

    it 'a pedra pede a picareta; a falha do teste dá o mínimo' do
      poe_objetos!(rocha)
      com('machado-de-pedra')
      expect { coleta('pedra-1-1') }.to raise_error(described_class::Recusa, 'precisa de picareta')

      com('picareta-de-pedra')
      fila.push(1, 2) # fica o 2; 2 + 2 + 2 = 6 < 10 → o mínimo (3 numa pedra grande)
      feito = coleta('pedra-1-1')
      expect(feito[:coleta]).to include(coletavel: 'pedra', ganhou: { 'pedra' => 3 })
      expect(feito[:coleta][:teste]).to include('sucesso' => false)
      expect(bloco.reload.objetos.first).to include('colhido_em' => 800)
    end
  end

  describe 'cavar' do
    # o chão mora nos vértices: a célula (3, 4) leva o chão dos 4 cantos
    def chao!(nome, col: 3, lin: 4)
      grades = bloco.reload.terreno.deep_dup
      bytes = Base64.strict_decode64(grades['grades']['chao']).bytes
      [[col, lin], [col + 1, lin], [col, lin + 1], [col + 1, lin + 1]].each do |c, l|
        bytes[l * (bloco.colunas + 1) + c] = MapaBloco::CHAO.index(nome)
      end
      grades['grades']['chao'] = Base64.strict_encode64(bytes.pack('C*'))
      bloco.update!(terreno: grades)
    end

    def cava(col: 3, lin: 4)
      described_class.cava!(ana, mapa: mapa, col: col, lin: lin, minuto: 800, mundo: mundo)
    end

    it 'sem pá recusa; com ela a terra dá terra e a areia, areia; a grama não se cava' do
      chao!('terra')
      expect { cava }.to raise_error(described_class::Recusa, 'precisa de pá')

      com('pa-de-pedra')
      fila.push(9, 4)
      feito = cava
      expect(feito[:cava]).to include(col: 3, lin: 4, chao: 'terra', ganhou: { 'terra' => 3 })
      expect(feito[:cava][:teste]).to include('sucesso' => true, 'vantagem' => 'vantagem')
      expect(Sobreviventes::Inventario.quantidades(ana)).to include('terra' => 3)

      chao!('areia')
      fila.push(9, 4)
      expect(cava[:cava]).to include(chao: 'areia', ganhou: { 'areia' => 3 })

      chao!('grama')
      expect { cava }.to raise_error(described_class::Recusa, 'aqui não se cava')
    end

    it 'R7: na beira do riacho a terra sai como argila (a forja de pedra pede argila); longe da água, terra' do
      chao!('terra')
      com('pa-de-pedra')
      fila.push(9, 4)
      expect(cava[:cava]).to include(ganhou: { 'terra' => 3 })

      terreno = bloco.reload.terreno.deep_dup
      bytes = Base64.strict_decode64(terreno['grades']['agua']).bytes
      bytes[4 * bloco.colunas + 5] = MapaBloco::VOCABULARIO_DAS_GRADES['agua'].index('riacho') # a 2 células da (3, 4)
      terreno['grades']['agua'] = Base64.strict_encode64(bytes.pack('C*'))
      bloco.update!(terreno: terreno)
      fila.push(9, 4)
      expect(cava[:cava]).to include(chao: 'terra', ganhou: { 'argila' => 3 })
      expect { cava(col: 99, lin: 99) }.to raise_error(described_class::Recusa, 'fora do mapa')
    end
  end
end
