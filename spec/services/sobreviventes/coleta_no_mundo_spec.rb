# frozen_string_literal: true

require 'rails_helper'

# As correções da revisão às cegas do L1.12 (14/10): a fabricação repetida no mesmo minuto, a volta com o bloco na chave,
# o "de pé" conferido dentro da trava e a corrida do catálogo vazio.
RSpec.describe Sobreviventes::ColetaNoMundo do
  let(:group)  { create(:group) }
  let(:mundo)  { create(:mundo, group: group, epoca_em: Time.utc(2026, 10, 9, 12), minuto_na_epoca: 720, fator: 40) }
  let(:vila)   { create(:vila, group: group) }
  let(:ana)    { create(:sobrevivente, vila: vila) }
  let(:mapa)   { create(:battle_map, :vila, group: group) }

  before { Sobreviventes::CatalogoDaColeta.semeia! }

  describe '.fabrica!' do
    it 'a fabricação igual do MESMO minuto, já entregue, é recusada e os itens não somem' do
      Sobreviventes::Inventario.adiciona!(ana, 'pedra' => 4)
      described_class.fabrica!(ana, api_index: 'lasca-de-pedra', minuto: 726, mundo: mundo)
      evento = mundo.eventos.find_by(tipo: 'fabrica')
      Mundo::Agenda::Fabrica.call(evento, Mundo::Relogio.momento(evento.minuto))
      evento.update!(processado_em: Time.utc(2026, 10, 9, 12, 1))
      expect(Sobreviventes::Inventario.quantidades(ana)).to eq('pedra' => 2, 'lasca-de-pedra' => 1)

      expect { described_class.fabrica!(ana, api_index: 'lasca-de-pedra', minuto: 726, mundo: mundo) }
        .to raise_error(Sobreviventes::Coleta::Recusa, /já foi entregue/)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('pedra' => 2, 'lasca-de-pedra' => 1)

      # no minuto seguinte a chave é outra
      feito = described_class.fabrica!(ana, api_index: 'lasca-de-pedra', minuto: 727, mundo: mundo)
      expect(feito).to include(desde: 727)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('lasca-de-pedra' => 1)
    end
  end

  # R4 (DD-188): a estaca rende 2 por lenha e é do Tomé (R7: na carpintaria dele); a tocha de poste é do Bruno; o trecho e o portão gastam as estacas
  describe '.fabrica! das receitas de ofício (R4)' do
    let(:bloco) { create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0) }
    let(:estado) { 'trancado' }

    def vila_da_coluna!(tome:, bruno: 'trancado')
      moradores = [{ 'id' => 'tome', 'estado' => tome }, { 'id' => 'bruno', 'estado' => bruno }]
      mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => { 'col' => 20, 'lin' => 20, 'moradores' => moradores }))
    end

    def fabrica!(api, minuto: 726)
      described_class.fabrica!(ana, api_index: api, minuto: minuto, mundo: mundo, mapa: mapa, col: 6, lin: 5)
    end

    before do
      bloco
      Sobreviventes::Inventario.adiciona!(ana, 'bancada-de-trabalho' => 1)
      Sobreviventes::Acampamento.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'bancada-de-trabalho', minuto: 700)
      # R7: a estaca é da carpintaria (do Tomé), que fica a 2 células de quem fabrica; a bancada segue para o resto
      carpintaria = { 'id' => 'peca-carpintaria-8-8', 'tipo' => 'peca', 'peca' => Sobreviventes::Termica::CARPINTARIA, 'col' => 8,
                      'lin' => 8, 'posta_em' => 0, 'posta_por' => 0, 'colunas' => 3, 'linhas' => 4, 'rumo' => 'u' }
      bloco.reload.update!(objetos: bloco.objetos + [carpintaria])
    end

    it 'a estaca: lenha 1 → 2 estacas em 10 s, só com o Tomé fora da casa trancada' do
      Sobreviventes::Inventario.adiciona!(ana, 'lenha' => 2)
      expect { fabrica!('estaca-de-madeira') }.to raise_error(Sobreviventes::Coleta::Recusa, 'o Tomé ainda não está na vila')
      vila_da_coluna!(tome: 'trancado')
      expect { fabrica!('estaca-de-madeira') }.to raise_error(Sobreviventes::Coleta::Recusa, 'o Tomé ainda não está na vila')
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('lenha' => 2)

      vila_da_coluna!(tome: 'morando')
      feito = fabrica!('estaca-de-madeira')
      expect(feito).to include(receita: 'estaca-de-madeira', gastou: { 'lenha' => 1 })
      evento = mundo.eventos.find_by(tipo: 'fabrica')
      expect(evento.dados['sai']).to eq('estaca-de-madeira' => 2)
      Mundo::Agenda::Fabrica.call(evento, Mundo::Relogio.momento(evento.minuto))
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('lenha' => 1, 'estaca-de-madeira' => 2)
    end

    it 'o trecho gasta 3 estacas e o portão 6 estacas + 1 corda (na bancada, sem exigir o Tomé)' do
      Sobreviventes::Inventario.adiciona!(ana, 'estaca-de-madeira' => 8, 'corda-de-fibra' => 1)
      fabrica!('trecho-de-palicada', minuto: 726)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('estaca-de-madeira' => 5, 'corda-de-fibra' => 1)
      evento = mundo.eventos.find_by(tipo: 'fabrica')
      Mundo::Agenda::Fabrica.call(evento, Mundo::Relogio.momento(evento.minuto))
      evento.update!(processado_em: Time.utc(2026, 10, 9, 12, 1))
      expect { fabrica!('portao-da-palicada', minuto: 727) }.to raise_error(Sobreviventes::Coleta::Recusa, /falta 1 estaca-de-madeira/)
    end

    it 'a tocha de poste é do Bruno: graveto 2 + couro 1 + fibra 1' do
      Sobreviventes::Inventario.adiciona!(ana, 'graveto' => 2, 'couro' => 1, 'fibra' => 1)
      vila_da_coluna!(tome: 'morando', bruno: 'trancado')
      expect { fabrica!('tocha-de-poste') }.to raise_error(Sobreviventes::Coleta::Recusa, 'o Bruno ainda não está na vila')
      vila_da_coluna!(tome: 'morando', bruno: 'morando')
      expect(fabrica!('tocha-de-poste')).to include(gastou: { 'couro' => 1, 'fibra' => 1, 'graveto' => 2 })
    end
  end

  # R7: a estaca e as armas são da carpintaria (a peça posta, com o Tomé em casa); a forja de pedra se monta na bancada com a Ise
  # em casa, a picareta e a pá na mão, pedra e argila
  describe '.fabrica! das oficinas (R7)' do
    let(:bloco) { create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0) }

    def vila_da_coluna!(*ids)
      moradores = ids.map { |id| { 'id' => id, 'estado' => 'morando' } }
      mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => { 'col' => 20, 'lin' => 20, 'moradores' => moradores }))
    end

    def fabrica!(api, minuto: 726)
      described_class.fabrica!(ana, api_index: api, minuto: minuto, mundo: mundo, mapa: mapa, col: 6, lin: 5)
    end

    before do
      bloco
      Sobreviventes::Inventario.adiciona!(ana, 'bancada-de-trabalho' => 1)
      Sobreviventes::Acampamento.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'bancada-de-trabalho', minuto: 700)
    end

    it 'a estaca recusa na bancada: precisa da carpintaria perto, mesmo com o Tomé em casa' do
      vila_da_coluna!('tome')
      Sobreviventes::Inventario.adiciona!(ana, 'lenha' => 1)
      expect { fabrica!('estaca-de-madeira') }.to raise_error(Sobreviventes::Coleta::Recusa, 'precisa da carpintaria perto')
    end

    it 'a forja de pedra pede a Ise, a picareta e a pá; sai o kit que se coloca só dentro da vila' do
      Sobreviventes::Inventario.adiciona!(ana, 'pedra' => 8, 'argila' => 4)
      expect { fabrica!('forja-de-pedra-montada') }.to raise_error(Sobreviventes::Coleta::Recusa, /a Ise ainda não está na vila/)

      vila_da_coluna!('ise')
      expect { fabrica!('forja-de-pedra-montada') }.to raise_error(Sobreviventes::Coleta::Recusa, /faltam a picareta e a pá/)
      Sobreviventes::Inventario.adiciona!(ana, 'picareta-de-pedra' => 1, 'pa-de-pedra' => 1)
      expect(fabrica!('forja-de-pedra-montada')).to include(gastou: { 'argila' => 4, 'pedra' => 8 })
      # as ferramentas não se gastam
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to include('picareta-de-pedra' => 1, 'pa-de-pedra' => 1)
    end
  end

  describe '.coleta!' do
    it 'dois objetos de id igual em blocos diferentes, colhidos no mesmo minuto, ganham uma volta cada' do
      galho = ->(col) { { 'id' => 'galho-repetido', 'tipo' => 'coletavel', 'coletavel' => 'galhos_no_chao', 'col' => col, 'lin' => 2 } }
      create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0, objetos: [galho.call(3)])
      create(:mapa_bloco, battle_map: mapa, bc: 1, bl: 0, objetos: [galho.call(43)])

      [[0, 0], [1, 0]].each do |bc, bl|
        described_class.coleta!(ana, mapa: mapa, bc: bc, bl: bl, objeto_id: 'galho-repetido', minuto: 726, mundo: mundo)
      end
      voltas = mundo.eventos.where(tipo: 'regenera').order(:id)
      expect(voltas.map { |e| [e.dados['bc'], e.dados['bl']] }).to eq([[0, 0], [1, 0]])
      expect(voltas.map(&:chave)).to eq(["regenera:mapa-#{mapa.id}:b-0-0:galho-repetido:min-726",
                                        "regenera:mapa-#{mapa.id}:b-1-0:galho-repetido:min-726"])
    end

    it 'confere o de pé DENTRO da trava: quem caiu depois da conferência do controller não coleta' do
      create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0,
                          objetos: [{ 'id' => 'g', 'tipo' => 'coletavel', 'coletavel' => 'galhos_no_chao', 'col' => 3, 'lin' => 2 }])
      ana # de pé na memória do controller…
      Sobrevivente.find(ana.id).update!(pv: 0, caido_em: 725) # …e caído pela agenda antes da trava

      expect { described_class.coleta!(ana, mapa: mapa, bc: 0, bl: 0, objeto_id: 'g', minuto: 726, mundo: mundo) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'o sobrevivente não está de pé')
      expect { described_class.fabrica!(ana, api_index: 'lasca-de-pedra', minuto: 726, mundo: mundo) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'o sobrevivente não está de pé')
      expect { described_class.agua!(ana, mapa: mapa, col: 3, lin: 2, acao: 'beber') }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'o sobrevivente não está de pé')
      expect(MapaBloco.find_by(battle_map: mapa, bc: 0, bl: 0).objetos.size).to eq(1)
    end
  end

  describe 'CatalogoDaColeta.garante!' do
    it 'a primeira chamada que perde a corrida do índice único tenta de novo uma vez' do
      vezes = 0
      allow(Sobreviventes::CatalogoDaColeta).to receive(:completo?).and_return(false, true)
      allow(Sobreviventes::CatalogoDaColeta).to receive(:semeia!).and_wrap_original do |original|
        vezes += 1
        raise ActiveRecord::RecordNotUnique, 'duplicate key value violates unique constraint' if vezes == 1

        original.call
      end
      expect { Sobreviventes::CatalogoDaColeta.garante! }.not_to raise_error
      expect(vezes).to eq(1)
    end

    it 'a segunda falha seguida sobe' do
      allow(Sobreviventes::CatalogoDaColeta).to receive(:completo?).and_return(false)
      allow(Sobreviventes::CatalogoDaColeta).to receive(:semeia!).and_raise(ActiveRecord::RecordNotUnique)
      expect { Sobreviventes::CatalogoDaColeta.garante! }.to raise_error(ActiveRecord::RecordNotUnique)
      expect(Sobreviventes::CatalogoDaColeta).to have_received(:semeia!).twice
    end
  end

  # C4: a carne crua estraga em 1440 min de jogo; a receita de ofício rola o teste (com a falha dando outra coisa)
  describe 'a validade e as receitas com teste (C4)' do
    it 'a carne crua colhida some do inventário depois de 1440 min, sem tocar no que não estraga' do
      Sobreviventes::Inventario.adiciona!(ana, { 'carne-crua' => 2 }, minuto: 1000)
      Sobreviventes::Inventario.adiciona!(ana, 'pedra' => 1)
      expect(ana.itens.joins(:item).find_by!(items: { api_index: 'carne-crua' }).validades).to eq([[2, 2440]])
      expect(Sobreviventes::Inventario.estraga!(ana, 2440)).to eq({})
      expect(Sobreviventes::Inventario.quantidades(ana)).to eq('carne-crua' => 2, 'pedra' => 1)
      expect(Sobreviventes::Inventario.estraga!(ana, 2441)).to eq('carne-crua' => 2)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('pedra' => 1)
    end

    it 'defumar (carne-seca) na fogueira: o grau multiplica a saída (bom 1,25 → 1) e a falha com 1 unidade perde a entrada' do
      bloco = create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0)
      Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1, 'lasca-de-pedra' => 1)
      Sobreviventes::Acampamento.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'fogueira-montada', minuto: 700)
      fogo = bloco.reload.objetos.find { |o| o['peca'] == Sobreviventes::Termica::FOGUEIRA_PECA }
      bloco.update!(objetos: bloco.objetos.map { |o| o.equal?(fogo) ? o.merge('acesa' => true, 'apaga_em' => 5000) : o })
      Sobreviventes::Inventario.adiciona!(ana, 'carne-crua' => 2)

      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(15)
      bom = described_class.fabrica!(ana, api_index: 'carne-seca', minuto: 726, mundo: mundo, mapa: mapa, col: 6, lin: 5)
      expect(bom[:teste]).to include(sucesso: true, cd: 10, ferramenta: nil, modo: 'desvantagem')
      expect(bom).to include(grau: 'bom', sai: { 'carne-seca' => 1 })
      expect(bom[:gastou]).to eq('carne-crua' => 1)

      mundo.eventos.destroy_all
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(1)
      mau = described_class.fabrica!(ana, api_index: 'carne-seca', minuto: 727, mundo: mundo, mapa: mapa, col: 6, lin: 5)
      expect(mau).to include(grau: 'falha_grave', sai: {}, gastou: { 'carne-crua' => 1 })
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).not_to include('carne-crua')
    end
  end
end
