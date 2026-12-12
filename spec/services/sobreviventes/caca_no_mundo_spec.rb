# frozen_string_literal: true

require 'rails_helper'

# O abate da carcaça (doc 52 C4): carnear, esfolar, veneno e troféu. O d20 sai fixo pelo stub da fonte HMAC (Dados::Fonte::Hmac#d).
RSpec.describe Sobreviventes::CacaNoMundo do
  let(:group)  { create(:group) }
  let(:mundo)  { create(:mundo, group: group) }
  let(:vila)   { create(:vila, group: group) }
  let(:ana)    { create(:sobrevivente, vila: vila) } # FOR 15, DES +2, SAB +1, Sobrevivência (+2)
  let(:mapa)   { create(:battle_map, :vila, group: group) }
  let(:verao)  { (Mundo::Relogio::DIAS_NA_ESTACAO * 1440) + (12 * 60) }
  let(:cervo) do
    described_class.novo_bicho('cervo', 10, 10).merge('estado' => 'abatido', 'pv' => 0)
  end

  before do
    Sobreviventes::CatalogoDaColeta.semeia!
    create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0, objetos: [cervo])
    Sobreviventes::Inventario.adiciona!(ana, 'lasca-de-pedra' => 1)
  end

  def abate(acao, em: verao, quem: ana)
    described_class.abate!(quem, mapa: mapa, bc: 0, bl: 0, objeto_id: cervo['id'], col: 9, lin: 10, acao: acao, minuto: em,
                                 mundo: mundo)[:abate]
  end

  def d20(*valores)
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(*valores)
  end

  def carcaca
    mapa.mapa_blocos.find_by!(bc: 0, bl: 0).objetos.find { |o| o['id'] == cervo['id'] }
  end

  it 'com o dado fixo o espólio é sempre o mesmo: carne inteira no verão e a pele pela lâmina, a carcaça fica no bloco' do
    d20(15)
    carne = abate('carnear')
    expect(carne).to include(acao: 'carnear', ganho: { 'carne-crua' => 12 }, minutos: 30, ocupado_ate: verao + 30)
    expect(carne[:teste]).to include(dados: [15], modo: 'normal', total: 18, cd: 10, atributo: 'wis', sucesso: true)
    expect(carne[:resta]).to include(carne: 0, pele: true, trofeus: true, veneno: false)
    expect(Sobreviventes::Inventario.quantidades(ana)).to include('carne-crua' => 12)
    expect(carcaca['abate']).to include('carne_resta' => 0)
    expect(mundo.eventos.where(tipo: 'repovoa').count).to eq(1)
  end

  it 'sem as ferramentas de curtidor o esfolar rola dois d20 com desvantagem e vale o menor' do
    d20(17, 9)
    pele = abate('esfolar')
    expect(pele[:teste]).to include(dados: [17, 9], modo: 'desvantagem', total: 12, cd: 12, atributo: 'wis', ferramenta: nil,
                                    sucesso: true, margem: 0)
    expect(pele).to include(ganho: { 'couro-cru' => 2 }, estado: 'inteiro', minutos: 30)
    expect { abate('esfolar') }.to raise_error(Sobreviventes::Caca::Recusa, /ocupado até o minuto #{verao + 30}/)
    expect { abate('esfolar', em: verao + 31) }.to raise_error(Sobreviventes::Caca::Recusa, 'a carcaça já foi esfolada')
  end

  it 'com as ferramentas de curtidor o esfolar é DES + proficiência, vantagem pela Sobrevivência; +5 dá a pele boa' do
    ana.update!(ferramentas: ['Ferramentas de curtidor'])
    d20(18, 3)
    pele = abate('esfolar')
    expect(pele[:teste]).to include(dados: [18, 3], modo: 'vantagem', bonus: 4, total: 22, atributo: 'dex',
                                    ferramenta: 'Ferramentas de curtidor')
    expect(pele).to include(estado: 'bom', ganho: { 'couro-cru' => 2 })
  end

  it 'o carnear que falha deixa metade da carne e o teste fica guardado (a 2ª vez não rola de novo)' do
    d20(2)
    abate('carnear') # 2 + 3 = 5 < 10: sobram 6 de 12, e as 6 vêm
    expect(carcaca['abate']['teste_carnear']).to include('sucesso' => false)
    expect(Sobreviventes::Inventario.quantidades(ana)).to include('carne-crua' => 6)
    expect { abate('carnear', em: verao + 100) }.to raise_error(Sobreviventes::Caca::Recusa, 'já não resta carne na carcaça')
  end

  it 'a carga leva o que cabe e o resto fica na carcaça; sem espaço nenhum a ação é recusada' do
    d20(15)
    Sobreviventes::Inventario.adiciona!(ana, 'pedra' => 100) # com a lasca, sobra espaço para 9 das 12 porções
    carne = abate('carnear')
    expect(carne[:ganho]).to eq('carne-crua' => 9)
    expect(carne[:resta]).to include(carne: 3)
    Sobreviventes::Inventario.adiciona!(ana, 'pedra' => 5)
    expect { abate('carnear', em: verao + 100) }.to raise_error(Sobreviventes::Caca::Recusa, 'não cabe mais nada na carga')
  end

  it 'recusa sem lâmina, longe demais e bicho vivo' do
    Sobreviventes::Inventario.tira!(ana, 'lasca-de-pedra' => 1)
    expect { abate('carnear') }.to raise_error(Sobreviventes::Caca::Recusa, 'sem lâmina para abater')
    Sobreviventes::Inventario.adiciona!(ana, 'lasca-de-pedra' => 1)
    expect do
      described_class.abate!(ana, mapa: mapa, bc: 0, bl: 0, objeto_id: cervo['id'], col: 5, lin: 10, acao: 'carnear',
                                  minuto: verao, mundo: mundo)
    end.to raise_error(Sobreviventes::Caca::Recusa, 'longe demais')
  end

  it 'o veneno só sai da cobra; a falha por 5 ou mais é a mordida e o troféu vem uma vez' do
    cobra = described_class.novo_bicho('cobra', 12, 10).merge('estado' => 'abatido', 'pv' => 0)
    mapa.mapa_blocos.find_by!(bc: 0, bl: 0).update!(objetos: [cervo, cobra])
    expect { abate('veneno') }.to raise_error(Sobreviventes::Caca::Recusa, 'esta carcaça não tem veneno')
    d20(2) # INT +1, Natureza sem proficiência: 3 contra 20; a mordida: salvaguarda de CON 2 + 0 < 10
    mordido = described_class.abate!(ana, mapa: mapa, bc: 0, bl: 0, objeto_id: cobra['id'], col: 11, lin: 10, acao: 'veneno',
                                          minuto: verao, mundo: mundo)[:abate]
    expect(mordido[:ganho]).to eq({})
    expect(mordido[:envenenado]).to include(salvou: false)
    expect(mordido[:envenenado][:dano]).to be_positive
    expect(ana.reload.pv).to be < 8
    trofeu = abate('trofeu', em: verao + 100)
    expect(trofeu[:ganho]).to eq('galhada' => 1)
    expect { abate('trofeu', em: verao + 100) }.to raise_error(Sobreviventes::Caca::Recusa, 'o troféu já foi tirado')
  end
  # (doc 52 C5) os Passos sem Pegadas: o alerta do bicho cai à metade (para cima, mínimo 1)
  describe '.espanta! com os Passos sem Pegadas' do
    let(:vivo) { described_class.novo_bicho('cervo', 10, 10).merge('id' => 'bicho-cervo-vivo') }

    def espanta(minuto)
      mapa.mapa_blocos.find_by!(bc: 0, bl: 0).update!(objetos: [vivo])
      humor = Sobreviventes::PopulacaoDaFauna.humor(vivo, mapa.semente.to_i, minuto)
      alerta = humor['alerta_cel']
      # uma célula a mais que a metade (para cima), ainda dentro do alerta cheio
      col = 10 - (((alerta / 2.0).ceil) + 1)
      feito = described_class.espanta!(ana.reload, mapa: mapa, bc: 0, bl: 0, objeto_id: vivo['id'], col: col, lin: 10, minuto: minuto)
      [humor, alerta, [feito[:bicho]['col'], feito[:bicho]['lin']] != [10, 10]]
    end

    it 'com os Passos o bicho a X células não se espanta; sem eles, se espanta' do
      minuto = verao
      humor, alerta, fugiu = espanta(minuto)
      skip 'o cervo não é passivo/à vista neste minuto' unless humor['temperamento'] == 'passivo' && Sobreviventes::PopulacaoDaFauna.a_vista?(vivo, mapa.semente.to_i, minuto)
      expect(alerta).to be >= 3
      expect(fugiu).to be(true)

      ana.update!(tutorial: { 'magias' => { 'passos' => { 'ate_min' => minuto + 60 } } })
      expect(espanta(minuto).last).to be(false)
    end
  end

end
