# frozen_string_literal: true

require 'rails_helper'

# As oficinas dos artesãos e o lote do ofício (R7, `roteiro-dos-dias.md` §13): pôr a oficina arma a agenda; o lote só anda com
# cama, a oficina posta e comida no depósito; o dado é do servidor; as obras do Tomé, a horta da Lia e o minério do veio.
RSpec.describe Sobreviventes::Oficinas do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 9, 12) }
  let(:group)  { create(:group) }
  let!(:mundo) { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40) }
  let(:vila)   { create(:vila, group: group) }
  let(:mapa)   { create(:battle_map, :vila, group: group) }
  let!(:ana)   { create(:sobrevivente, vila: vila, nome: 'Ana') }
  let(:centro) { { 'col' => 50, 'lin' => 50 } }
  let(:moradores) do
    [{ 'id' => 'tome', 'estado' => 'morando', 'casa' => 0, 'cama' => 0 },
     { 'id' => 'ise', 'estado' => 'morando', 'casa' => 1, 'cama' => 1 },
     { 'id' => 'bruno', 'estado' => 'morando', 'casa' => 2, 'cama' => 2, 'peles' => 4 }]
  end
  let(:fila) { [] }
  let(:dia) { Mundo::Relogio::MINUTOS_NO_DIA }

  before do
    Sobreviventes::CatalogoDaColeta.semeia!
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
      fila.empty? ? original.call(lados) : fila.shift
    end
    [0, 1, 2].product([0, 1, 2]).each { |bc, bl| create(:mapa_bloco, battle_map: mapa, bc: bc, bl: bl, recursos_versao: Servidores::Recursos::VERSAO) }
    vila_da_coluna!(moradores)
    ana.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 50, 'lin' => 50, 'minuto' => 700 })
  end

  def vila_da_coluna!(lista, extra = {})
    atual = mapa.reload.recursos['vila_da_coluna'] || {}
    mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => atual.merge(centro).merge('casas' => [], 'marcos' => [], 'moradores' => lista).merge(extra)))
  end

  def morador(id)
    mapa.reload.recursos.dig('vila_da_coluna', 'moradores').find { |m| m['id'] == id }
  end

  def deposito
    described_class.deposito_de(mapa.reload.recursos['vila_da_coluna'])
  end

  def bloco_de(col, lin)
    mapa.mapa_blocos.find_by!(bc: col.div(MapaBloco::LADO), bl: lin.div(MapaBloco::LADO))
  end

  # a peça no bloco, como a `monta_a_peca!` a grava (sem kit): a pegada cresce para a direita e para cima
  def poe_a_peca!(peca, col, lin, extra = {})
    Sobreviventes::Acampamento.monta_a_peca!(mapa, col, lin, peca, 700, 0, nil, extra: extra)[:peca]
  end

  def deposita!(itens)
    described_class.deposita!(ana, mapa: mapa, itens: itens.transform_values(&:to_s))
  end

  def com(itens)
    Sobreviventes::Inventario.adiciona!(ana, itens)
  end

  # o d20 do dia (a margem de 12 com o Bruno +2 +2 de proficiência: 10 dá 14, o "sucesso")
  def lote!(minuto = 6 * 60 + (3 * dia))
    comeca = described_class.comeca!(mundo, mapa, minuto)
    termina = described_class.termina!(mundo, mapa, minuto + described_class::LOTE['duracao_min'])
    [comeca, termina]
  end

  describe 'os graus' do
    it 'a margem decide o grau e o grau a porcentagem (a metade para cima, no mínimo 1)' do
      expect(described_class.grau_de(-9)).to include('grau' => 'falha_grande')
      expect(described_class.grau_de(-5)).to include('grau' => 'falha_grande')
      expect(described_class.grau_de(-1)).to include('grau' => 'falha')
      expect(described_class.grau_de(0)).to include('grau' => 'sucesso')
      expect(described_class.grau_de(5)).to include('grau' => 'bom')
      expect(described_class.grau_de(10)).to include('grau' => 'otimo', 'pct' => 150)
      expect(described_class.quantas(5, described_class.grau_de(10))).to eq(8)
      expect(described_class.quantas(1, described_class.grau_de(-1))).to eq(1)
      expect(described_class.quantas(1, described_class.grau_de(-9))).to eq(0)
    end
  end

  describe 'pôr a oficina' do
    before { com('carpintaria-montada' => 2, 'forja-de-pedra-montada' => 1) }

    it 'a carpintaria posta na vila arma o lote das 6h; só uma, e só dentro da vila' do
      feito = Sobreviventes::Acampamento.coloca!(ana, mapa: mapa, col: 44, lin: 52, item: 'carpintaria-montada', minuto: 700)
      expect(feito[:peca]).to include('peca' => 'carpintaria', 'colunas' => 3, 'linhas' => 4, 'rumo' => 'u')
      evento = mundo.eventos.find_by(tipo: 'lote_do_oficio')
      expect(evento.minuto).to eq(dia + 360)
      expect(evento.dados).to include('mapa_id' => mapa.id, 'fase' => 'comeca')

      expect { Sobreviventes::Acampamento.coloca!(ana, mapa: mapa, col: 56, lin: 52, item: 'carpintaria-montada', minuto: 701) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'a vila já tem essa oficina')
      expect { Sobreviventes::Acampamento.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'forja-de-pedra-montada', minuto: 701) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'esta peça só se monta dentro da vila')
    end
  end

  describe 'o lote do Bruno no varal' do
    before do
      poe_a_peca!('varal_de_curtir', 46, 54)
      com('couro' => 3, 'fibra' => 4, 'carne-assada' => 2)
    end

    it 'sem comida no depósito, o Bruno não trabalha; com cama, varal e comida, faz o gibão (CA 11 + DES)' do
      deposita!('couro' => 3, 'fibra' => 4)
      comeca, = lote!
      expect(comeca).to include('lotes' => [], 'parados' => include('bruno' => 'sem_comida'))

      deposita!('carne-assada' => 1)
      comeca = described_class.comeca!(mundo, mapa, 7 * dia + 360)
      expect(comeca['lotes']).to eq(['bruno'])
      expect(morador('bruno')).to include('estado' => 'trabalhando', 'peles' => 2)
      expect(deposito['itens']).to eq('fibra' => 4)

      fila.push(10) # d20 10 + FOR... + mod 2 + prof 2 = 14 contra 12: sucesso
      feitos = described_class.termina!(mundo, mapa, 7 * dia + 360 + 480)
      expect(feitos.first).to include('npc' => 'bruno', 'produto' => 'gibao-de-pele', 'qtd' => 1, 'grau' => 'sucesso', 'total' => 14, 'cd' => 12)
      expect(deposito['itens']).to eq('fibra' => 4, 'gibao-de-pele' => 1)
      expect(morador('bruno')['estado']).to eq('morando')
      expect(deposito['lotes']).to eq({})
    end

    it 'sem cama ou sem o varal, o lote não começa' do
      deposita!('couro' => 3, 'carne-assada' => 1)
      vila_da_coluna!(moradores.map { |m| m['id'] == 'bruno' ? m.merge('cama' => nil) : m })
      expect(described_class.comeca!(mundo, mapa, 4 * dia + 360)['parados']).to include('bruno' => 'sem_cama')

      vila_da_coluna!(moradores)
      bloco = bloco_de(46, 54)
      bloco.update!(objetos: bloco.objetos.reject { |o| o['peca'] == 'varal_de_curtir' })
      expect(described_class.comeca!(mundo, mapa, 5 * dia + 360)['parados']).to include('bruno' => 'sem_oficina')
    end

    it 'o dado é do servidor: o mesmo mapa, artesão e dia rolam o mesmo d20; a falha grande devolve quase nada' do
      a = described_class.rola_o_lote(mundo, mapa, 'bruno', 3 * dia + 840)
      b = described_class.rola_o_lote(mundo, mapa, 'bruno', 3 * dia + 840)
      expect(a).to eq(b)
      expect(a['total']).to eq(a['natural'] + 4)

      deposita!('couro' => 3, 'carne-assada' => 1)
      described_class.comeca!(mundo, mapa, 8 * dia + 360)
      fila.push(1)
      feito = described_class.termina!(mundo, mapa, 8 * dia + 840).first
      expect(feito).to include('grau' => 'falha_grande', 'qtd' => 0)
    end

    it 'se o Bruno cai no meio do lote, o material e as peles voltam ao depósito' do
      deposita!('couro' => 3, 'carne-assada' => 1)
      described_class.comeca!(mundo, mapa, 8 * dia + 360)
      vila_da_coluna!(mapa.reload.recursos['vila_da_coluna']['moradores'].map { |m| m['id'] == 'bruno' ? m.merge('estado' => 'caido') : m })
      feito = described_class.termina!(mundo, mapa, 8 * dia + 840).first
      expect(feito).to include('npc' => 'bruno', 'interrompido' => true)
      expect(deposito['itens']).to include('couro' => 3)
      expect(morador('bruno')).to include('peles' => 4, 'estado' => 'caido')
    end
  end

  describe 'a forja da Ise' do
    before { poe_a_peca!('forja_de_pedra', 54, 46) }

    it 'a barra sai de 2 minérios + 1 carvão; a encomenda da espada curta pede 2 barras e couro' do
      com('minerio-de-ferro' => 2, 'carvao' => 1, 'carne-assada' => 2, 'barra-de-ferro' => 2, 'couro' => 1)
      deposita!('minerio-de-ferro' => 2, 'carvao' => 1, 'carne-assada' => 2, 'barra-de-ferro' => 2, 'couro' => 1)
      described_class.encomenda!(ana, mapa: mapa, npc: 'ise', produto: 'espada-curta')
      expect(deposito['encomendas']).to include('ise' => include('produto' => 'espada-curta'))

      fila.push(12) # 12 + 3 + 2 = 17: margem 5 = bom (125%): 1 espada
      lote!
      expect(deposito['itens']).to include('espada-curta' => 1, 'minerio-de-ferro' => 2, 'carvao' => 1)
      expect(deposito['itens']).not_to include('barra-de-ferro')
    end

    it 'só dentro da vila: quem está longe não deposita, e o artesão da Lia não aceita encomenda' do
      com('couro' => 1)
      ana.update!(posicao: ana.posicao.merge('col' => 5, 'lin' => 5))
      expect { deposita!('couro' => 1) }.to raise_error(Sobreviventes::Coleta::Recusa, 'só dentro da vila')
      ana.update!(posicao: ana.posicao.merge('col' => 50, 'lin' => 50))
      expect { described_class.encomenda!(ana, mapa: mapa, npc: 'lia', produto: 'x') }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'esse morador não aceita encomenda')
    end
  end

  describe 'o Tomé ergue obras' do
    before do
      poe_a_peca!('carpintaria', 44, 52)
      com('lenha' => 12, 'estaca-de-madeira' => 4, 'corda-de-fibra' => 2, 'carne-assada' => 3)
      deposita!('lenha' => 12, 'estaca-de-madeira' => 4, 'corda-de-fibra' => 2, 'carne-assada' => 3)
    end

    it 'a casa pequena sai em 1 lote no lugar marcado, e a encomenda se cumpre' do
      described_class.encomenda!(ana, mapa: mapa, npc: 'tome', produto: 'casa_pequena', col: 56, lin: 56, rumo: 'u')
      fila.push(10) # 10 + 2 + 2 = 14
      feito = lote!.last.first
      expect(feito).to include('npc' => 'tome', 'produto' => 'casa_pequena', 'qtd' => 1)
      expect(feito['obra']).to include('ok' => true, 'peca' => 'casa_pequena', 'evento' => 'casa_erguida', 'col' => 56, 'lin' => 56)

      casa = bloco_de(56, 56).objetos.find { |o| o['peca'] == 'casa_pequena' }
      expect(casa).to include('colunas' => 4, 'linhas' => 2, 'lugares' => 2, 'rumo' => 'u')
      expect(deposito['itens']).to eq('carne-assada' => 2)
      expect(deposito['encomendas']).to eq({})
    end

    it 'o teste que falha devolve o material e a encomenda fica para o dia seguinte' do
      described_class.encomenda!(ana, mapa: mapa, npc: 'tome', produto: 'casa_pequena', col: 56, lin: 56)
      fila.push(2) # 2 + 2 + 2 = 6: margem -6
      feito = lote!.last.first
      expect(feito['obra']).to include('ok' => false, 'motivo' => 'teste')
      expect(deposito['itens']).to include('lenha' => 12, 'estaca-de-madeira' => 4, 'corda-de-fibra' => 2)
      expect(deposito['encomendas']).to include('tome')
      expect(bloco_de(56, 56).objetos.map { |o| o['peca'] }).not_to include('casa_pequena')
    end

    it 'a paliçada reforçada e a torre só depois da 1ª defesa' do
      com('estaca-de-madeira' => 6, 'corda-de-fibra' => 1)
      deposita!('estaca-de-madeira' => 6, 'corda-de-fibra' => 1)
      described_class.encomenda!(ana, mapa: mapa, npc: 'tome', produto: 'palicada_reforcada', col: 50, lin: 66)
      expect(described_class.comeca!(mundo, mapa, 2 * dia + 360)['parados']).to include('tome' => 'antes_da_defesa')

      vila_da_coluna!(moradores, 'primeira_defesa_em' => 10)
      expect(described_class.comeca!(mundo, mapa, 3 * dia + 360)['lotes']).to eq(['tome'])
    end
  end

  describe 'a horta' do
    let(:lia) { { 'id' => 'lia', 'estado' => 'morando', 'casa' => 0, 'cama' => 0 } }

    # água a 3 células do canteiro: a grade `agua` do bloco do centro
    def agua!(col, lin)
      bloco = bloco_de(col, lin)
      terreno = bloco.terreno.deep_dup
      bytes = Base64.strict_decode64(terreno['grades']['agua']).bytes
      bytes[(lin - bloco.bl * MapaBloco::LADO) * bloco.colunas + (col - bloco.bc * MapaBloco::LADO)] = MapaBloco::VOCABULARIO_DAS_GRADES['agua'].index('riacho')
      terreno['grades']['agua'] = Base64.strict_encode64(bytes.pack('C*'))
      bloco.update!(terreno: terreno)
    end

    it 'o canteiro se cava com a pá, perto da água e dentro da vila, no máximo 4' do
      com('pa-de-pedra' => 1)
      expect { described_class.cava_canteiro!(ana, mapa: mapa, col: 52, lin: 48, minuto: 800, mundo: mundo) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'o canteiro pede água por perto')

      agua!(55, 48)
      feito = described_class.cava_canteiro!(ana, mapa: mapa, col: 52, lin: 48, minuto: 800, mundo: mundo)
      expect(feito[:canteiro]).to include('peca' => 'canteiro', 'estado' => 'vazio', 'col' => 52, 'lin' => 48)
      expect(mundo.eventos.where(tipo: 'lote_do_oficio').count).to eq(1)

      [[53, 48], [54, 48], [52, 47]].each { |c, l| described_class.cava_canteiro!(ana, mapa: mapa, col: c, lin: l, minuto: 800, mundo: mundo) }
      expect { described_class.cava_canteiro!(ana, mapa: mapa, col: 53, lin: 47, minuto: 800, mundo: mundo) }
        .to raise_error(Sobreviventes::Coleta::Recusa, /4 canteiros/)
    end

    it 'sem pá recusa' do
      agua!(55, 48)
      expect { described_class.cava_canteiro!(ana, mapa: mapa, col: 52, lin: 48, minuto: 800, mundo: mundo) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'precisa de pá')
    end

    it 'a Lia planta no lote dela (só se existe e mora) e a colheita sai 3 dias depois' do
      poe_a_peca!('canteiro', 52, 48)
      poe_a_peca!('canteiro', 53, 48)
      com('carne-assada' => 2)
      deposita!('carne-assada' => 2)

      expect(described_class.comeca!(mundo, mapa, 3 * dia + 360)['lotes']).to eq([]) # sem a Lia no registro

      vila_da_coluna!(moradores + [lia])
      fila.push(10) # 10 + 2 + 2 = 14: sucesso, 2 espigas por canteiro
      comeca, termina = lote!(4 * dia + 360)
      expect(comeca['lotes']).to eq(['lia'])
      expect(termina.first).to include('npc' => 'lia', 'qtd' => 2, 'rende' => 2)
      canteiros = bloco_de(52, 48).objetos.select { |o| o['peca'] == 'canteiro' }
      expect(canteiros).to all(include('estado' => 'plantado', 'colhe_em' => 4 * dia + 840 + 4320, 'rende' => 2))

      expect { described_class.colhe!(ana, mapa: mapa, col: 52, lin: 48, minuto: 5 * dia) }
        .to raise_error(Sobreviventes::Coleta::Recusa, /ainda não está maduro/)
      colheu = described_class.colhe!(ana, mapa: mapa, col: 52, lin: 48, minuto: 4 * dia + 840 + 4320)
      expect(colheu[:colheu]).to include(ganhou: { 'espiga-de-trigo' => 2 })
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to include('espiga-de-trigo' => 2)
      expect(bloco_de(52, 48).objetos.find { |o| o['id'] == 'peca-canteiro-52-48' }).to include('estado' => 'vazio')
    end
  end

  describe 'os veios de ferro' do
    it 'o servidor semeia até 3 veios na coroa em volta da vila, sempre os mesmos, sem repetir' do
      described_class.semeia_os_veios!(mapa)
      veios = mapa.reload.recursos['veios_de_ferro']
      expect(veios.size).to be_between(1, 3)
      distancias = veios.map { |v| Math.hypot(v['col'] - 50, v['lin'] - 50) }
      expect(distancias).to all(be_between(22, 46))
      expect(mapa.mapa_blocos.flat_map { |b| b.objetos.select { |o| o['peca'] == 'veio_de_ferro' } }.size).to eq(veios.size)

      described_class.semeia_os_veios!(mapa)
      expect(mapa.reload.recursos['veios_de_ferro']).to eq(veios)
      expect(mapa.mapa_blocos.flat_map { |b| b.objetos.select { |o| o['peca'] == 'veio_de_ferro' } }.size).to eq(veios.size)
    end

    it 'a picareta extrai 1 a 3 minérios e o veio esgota' do
      described_class.semeia_os_veios!(mapa)
      veio = mapa.mapa_blocos.flat_map(&:objetos).find { |o| o['peca'] == 'veio_de_ferro' }
      bloco = bloco_de(veio['col'], veio['lin'])
      extrai = -> { described_class.extrai_minerio!(ana, mapa: mapa, bc: bloco.bc, bl: bloco.bl, objeto_id: veio['id'], minuto: 800, mundo: mundo) }

      expect { extrai.call }.to raise_error(Sobreviventes::Coleta::Recusa, 'precisa de picareta')
      com('picareta-de-pedra' => 1)
      fila.push(15, 15) # vantagem ou não, passa a CD
      feito = extrai.call
      expect(feito[:extraiu]).to include(ganhou: { 'minerio-de-ferro' => 3 }, estoque: 9)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to include('minerio-de-ferro' => 3)

      bloco.reload.update!(objetos: bloco.objetos.map { |o| o['id'] == veio['id'] ? o.merge('estoque' => 0) : o })
      expect { extrai.call }.to raise_error(Sobreviventes::Coleta::Recusa, 'o veio está esgotado')
    end
  end

  describe 'o que o artesão faz vale no jogo' do
    it 'o gibão de pele dá CA 11 + DES; a capa de pele soma +1 na faixa térmica (RC-05) e a parte roupa aparece' do
      com('gibao-de-pele' => 1, 'capa-de-pele' => 1)
      expect(Sobreviventes::Equipamento.ca_do(ana)).to eq(10 + ana.modificador('dex'))
      Sobreviventes::Equipamento.vestir!(ana, 'gibao-de-pele', 'armor')
      expect(Sobreviventes::Equipamento.ca_do(ana.reload)).to eq(11 + ana.modificador('dex'))

      sem = Sobreviventes::Termica.faixa(base: 'gelada')
      expect(sem['partes']).not_to include('roupa')
      Sobreviventes::Equipamento.vestir!(ana, 'capa-de-pele', 'clothing')
      expect(Sobreviventes::Equipamento.frio_do(ana.reload)).to eq(1)
      com_capa = Sobreviventes::Termica.faixa(base: 'gelada', roupa: Sobreviventes::Equipamento.frio_do(ana))
      expect(com_capa['partes']).to include('roupa' => 1)
      expect(com_capa['correcao']).to eq(sem['correcao'] + 1)
    end

    it 'a paliçada reforçada aguenta a 1ª derrota (perde 1 de resistência) e cai na 2ª; o trecho comum cai de uma vez' do
      reforcada = poe_a_peca!('palicada_reforcada', 50, 66)
      expect(reforcada).to include('resiste' => 2)
      blocos = mapa.mapa_blocos.to_a
      expect(Sobreviventes::Defesa.send(:quebra_um_trecho!, blocos, [50, 66])).to eq([50, 66, true])
      expect(bloco_de(50, 66).objetos.find { |o| o['peca'] == 'palicada_reforcada' }).to include('resiste' => 1)
      expect(Sobreviventes::Defesa.send(:quebra_um_trecho!, mapa.mapa_blocos.reload.to_a, [50, 66])).to eq([50, 66, false])
      expect(bloco_de(50, 66).objetos.map { |o| o['peca'] }).not_to include('palicada_reforcada')
    end
  end
end
