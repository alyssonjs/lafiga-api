# frozen_string_literal: true

require 'rails_helper'

# A classe do sobrevivente (R6, `roteiro-dos-dias.md` §12): a escolha só depois da 1ª defesa e só uma vez, o PV do nível 1 por
# classe, a proficiência no ataque, o Duelismo, o Retomar o Fôlego, a Mão Mágica, o Raio de Fogo, as armas na carpintaria com o Tomé.
RSpec.describe 'Api::V1::Player::GroupClasseController', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 19, 12) }
  let(:dono) { create(:user) }
  let(:base) { "/api/v1/player/servidores/#{@servidor.id}/vila" }
  let(:moradores) do
    [{ 'id' => 'tome', 'nome' => 'Tomé', 'oficio' => 'construtor', 'estado' => 'morando', 'casa' => 0 },
     { 'id' => 'ise', 'nome' => 'Dona Ise', 'oficio' => 'ferreira', 'estado' => 'morando', 'casa' => 1 },
     { 'id' => 'bruno', 'nome' => 'Bruno', 'oficio' => 'coureiro', 'estado' => 'morando', 'casa' => 2 }]
  end

  before do
    travel_to(inicio) do
      @servidor, = Servidores::Cria.call(user: dono, semente: 7)
      post "/api/v1/player/servidores/#{@servidor.id}/vila/entrar", headers: bearer_headers_for(dono), as: :json
      @mapa = @servidor.reload.mapa_em_blocos
      # a matriz padrão: FOR 15 (+2), DES 14 (+2), CON 13 (+1), INT 12 (+1), SAB 10, CAR 8
      @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono, pv: 8, pv_max: 8,
                                            atributos: { 'str' => 15, 'dex' => 14, 'con' => 13, 'int' => 12, 'wis' => 10, 'cha' => 8 })
      Sobreviventes::CatalogoDaColeta.semeia!
    end
    @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => { 'col' => 12, 'lin' => 12, 'casas' => [], 'marcos' => [],
                                                                       'moradores' => moradores }))
    # o d20 sai 10 e os outros dados 4: o total do ataque mostra o bônus de proficiência (10 + FOR 2 [+ 2])
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original { |_o, lados| lados == 20 ? 10 : 4 }
  end

  def pede(caminho, corpo = {}, depois: 1.second, metodo: :post)
    travel_to(inicio + depois) do
      if metodo == :get
        get "#{base}/#{caminho}", headers: bearer_headers_for(dono), as: :json
      else
        post "#{base}/#{caminho}", params: corpo, headers: bearer_headers_for(dono), as: :json
      end
    end
    response.parsed_body
  end

  def vence_a_defesa!
    centro = @mapa.reload.recursos['vila_da_coluna']
    @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => centro.merge('primeira_defesa_em' => 10)))
  end

  def escolhe(classe, pericias, estilo: nil)
    pede('classe/escolher', { classe: classe, pericias: pericias, estilo: estilo }.compact)
  end

  def poe(col, lin, especie = 'coelho')
    corpo = pede('caca/por', { battle_map_id: @mapa.id, col: col, lin: lin, especie: especie })
    corpo.fetch('bicho', nil) || raise("não pôs o bicho: #{corpo}")
  end

  def alvo(bicho, col:, lin:)
    { battle_map_id: @mapa.id, bc: bicho['col'].div(MapaBloco::LADO), bl: bicho['lin'].div(MapaBloco::LADO),
      objeto_id: bicho['id'], col: col, lin: lin }
  end

  def veste(item, casa = 'main_hand')
    Sobreviventes::Inventario.adiciona!(@sobrevivente, item => 1)
    Sobreviventes::Equipamento.vestir!(@sobrevivente, item, casa)
  end

  describe 'a escolha' do
    it 'só abre depois da 1ª defesa e só vale uma vez' do
      antes = pede('classe', metodo: :get)
      expect(antes['classe']).to include('aberta' => false, 'escolhida' => false)
      expect(antes['classe']['classes'].map { |c| c['id'] }).to eq(%w[fighter ranger wizard])
      recusa = escolhe('fighter', %w[acrobatics history])
      expect(response).to have_http_status(:unprocessable_entity)
      expect(recusa['errors']).to eq('a classe se escolhe depois da primeira defesa da vila')

      vence_a_defesa!
      expect(pede('classe', metodo: :get)['classe']).to include('aberta' => true)
      feito = escolhe('fighter', %w[acrobatics history], estilo: 'duelismo')
      expect(response).to have_http_status(:created)
      expect(feito['sobrevivente']['classe']).to include('id' => 'fighter', 'pericias' => %w[acrobatics history],
                                                         'estilo_de_luta' => 'duelismo')
      expect(feito['sobrevivente']['classe']['folego']).to include('dado' => '1d10', 'gasto' => false)

      outra = escolhe('wizard', %w[arcana history])
      expect(response).to have_http_status(:unprocessable_entity)
      expect(outra['errors']).to eq('a classe já foi escolhida')
    end

    it 'o servidor valida a classe da lista, as perícias da lista certa e as que o sobrevivente ainda não tem' do
      vence_a_defesa!
      expect(escolhe('paladin', %w[athletics history])['errors']).to eq('classe fora da lista')
      expect(escolhe('wizard', %w[stealth history])['errors']).to match(/escolha 2 perícia/)
      expect(escolhe('fighter', %w[acrobatics acrobatics])['errors']).to match(/escolha 2 perícia/)
      expect(escolhe('fighter', %w[acrobatics])['errors']).to match(/escolha 2 perícia/)
      expect(escolhe('fighter', %w[athletics history])['errors']).to eq('essa perícia você já tem; escolha outra')
      expect(@sobrevivente.reload.classe).to be_nil
    end

    it 'o PV do nível 1 é o máximo do dado de vida + CON, por classe (e o sem classe segue com o d8)' do
      expect(@sobrevivente.pv_max).to eq(8)
      vence_a_defesa!
      { 'fighter' => [%w[acrobatics history], 11], 'wizard' => [%w[arcana history], 7],
        'ranger' => [%w[nature perception insight], 11] }.each do |classe, (pericias, pv)|
        @sobrevivente.update!(classe: nil, pericias_da_classe: [], estilo_de_luta: nil, pv: 8, pv_max: 8)
        escolhe(classe, pericias)
        expect(response).to have_http_status(:created), response.parsed_body.to_s
        expect(@sobrevivente.reload).to have_attributes(pv_max: pv, pv: pv)
        expect(@sobrevivente.proficiente?(pericias.first)).to be(true)
      end
    end
  end

  describe 'a proficiência no ataque' do
    before do
      vence_a_defesa!
      Sobreviventes::Inventario.adiciona!(@sobrevivente, 'lanca-de-pedra' => 1)
    end

    # cada golpe num coelho novo (a célula muda: o abatido fica na dele) e numa janela de ataque nova
    def golpe_no_coelho(item)
      veste(item)
      @n = @n.to_i + 1
      bicho = poe(10, 10 + @n * 3)
      pede('caca/atacar', alvo(bicho, col: 9, lin: 10 + @n * 3).merge(modo: 'golpe'), depois: @n * 10.seconds)['ataque']
    end

    it 'sem classe segue como era (proficiente em qualquer arma)' do
      ataque = golpe_no_coelho('espada-de-madeira')
      expect(ataque).to include('proficiente' => true, 'duelismo' => false, 'total' => 14)
    end

    it 'o guerreiro soma +2 de proficiência e o Duelismo no dano; o mago perde o bônus na espada de madeira' do
      escolhe('fighter', %w[acrobatics history])
      ataque = golpe_no_coelho('espada-de-madeira')
      expect(ataque).to include('proficiente' => true, 'duelismo' => true, 'total' => 14)
      # 1d4 (4) + FOR 2 + Duelismo 2
      expect(ataque['dano']).to eq(8)

      @sobrevivente.update!(classe: nil, pericias_da_classe: [], estilo_de_luta: nil)
      escolhe('wizard', %w[arcana history])
      sem_prof = golpe_no_coelho('espada-de-madeira')
      expect(sem_prof).to include('proficiente' => false, 'duelismo' => false, 'total' => 12)
      com_cajado = golpe_no_coelho('cajado-entalhado')
      expect(com_cajado).to include('proficiente' => true, 'total' => 14)
    end

    it 'o Duelismo some com algo na outra mão (escudo ou a segunda arma)' do
      escolhe('fighter', %w[acrobatics history])
      veste('lanca-de-pedra', 'off_hand')
      ataque = golpe_no_coelho('espada-de-madeira')
      expect(ataque).to include('proficiente' => true, 'duelismo' => false)
      expect(ataque['dano']).to eq(6)
    end

    it 'o arco usa DES, gasta a flecha e metade cai no chão para recolher' do
      escolhe('ranger', %w[nature perception insight])
      veste('arco-curto')
      Sobreviventes::Inventario.adiciona!(@sobrevivente, 'flecha' => 5)
      bicho = poe(10, 10)
      ataque = pede('caca/atacar', alvo(bicho, col: 4, lin: 10).merge(modo: 'tiro'))['ataque']
      # 10 + DES 2 + proficiência 2; a 6 células ainda é o alcance normal (24 m = 16 células)
      expect(ataque).to include('modo' => 'tiro', 'proficiente' => true, 'total' => 14, 'desvantagem' => false)
      expect(Sobreviventes::Inventario.quantidades(@sobrevivente.reload)['flecha']).to eq(4)
      recolhivel = ataque.dig('flecha', 'recolhivel')
      no_chao = @mapa.mapa_blocos.flat_map(&:objetos).select { |o| o['coletavel'] == 'arma_no_chao' && o['item'] == 'flecha' }
      expect(no_chao.size).to eq(recolhivel ? 1 : 0)
    end

    it 'sem flecha na mochila o arco não atira' do
      escolhe('ranger', %w[nature perception insight])
      veste('arco-curto')
      bicho = poe(10, 10)
      recusa = pede('caca/atacar', alvo(bicho, col: 4, lin: 10).merge(modo: 'tiro'))
      expect(response).to have_http_status(:unprocessable_entity)
      expect(recusa['errors']).to eq('sem flecha na mochila')
    end
  end

  describe 'o fôlego do guerreiro' do
    before do
      vence_a_defesa!
      escolhe('fighter', %w[acrobatics history])
    end

    it 'cura 1d10 + 1, uma vez, e o descanso curto o devolve' do
      expect(pede('classe/folego')['errors']).to eq('os PV já estão cheios')
      @sobrevivente.update!(pv: 3)
      feito = pede('classe/folego')
      expect(response).to have_http_status(:ok)
      # o d10 sai 4 (os outros dados); +1 do nível
      expect(feito['folego']).to include('cura' => 5, 'pv' => 8)
      expect(@sobrevivente.reload.folego_gasto).to be(true)

      @sobrevivente.update!(pv: 3)
      de_novo = pede('classe/folego')
      expect(de_novo['errors']).to match(/já foi usado/)

      pede('saude/descanso_curto', { dados: 1 }, depois: 2.seconds)
      expect(response).to have_http_status(:ok), response.parsed_body.to_s
      expect(@sobrevivente.reload.folego_gasto).to be(false)

      # só o fôlego gasto, com o PV cheio: o descanso curto sem dado de vida o devolve
      @sobrevivente.update!(pv: @sobrevivente.pv_max, folego_gasto: true)
      pede('saude/descanso_curto', { dados: 0 }, depois: 3.seconds)
      expect(response).to have_http_status(:ok), response.parsed_body.to_s
      expect(@sobrevivente.reload.folego_gasto).to be(false)
    end

    it 'a sua classe é quem tem: o mago não retoma o fôlego' do
      @sobrevivente.update!(classe: 'wizard', pericias_da_classe: %w[arcana history], pv: 3)
      expect(pede('classe/folego')['errors']).to eq('a sua classe não tem Retomar o Fôlego')
    end
  end

  describe 'os truques do mago' do
    before do
      vence_a_defesa!
      escolhe('wizard', %w[arcana history])
    end

    it 'o Raio de Fogo é ataque mágico (INT) sem arma, a 36 m, e só quem o sabe' do
      bicho = poe(10, 10)
      ataque = pede('caca/atacar', alvo(bicho, col: 0, lin: 10).merge(modo: 'truque', truque: 'raio-de-fogo'))['ataque']
      # 10 + INT 1 + proficiência 2; a 10 células (15 m), dentro das 24
      expect(ataque).to include('modo' => 'truque', 'proficiente' => true, 'total' => 13)

      outro = poe(10, 50)
      longe = pede('caca/atacar', alvo(outro, col: 0, lin: 10).merge(modo: 'truque', truque: 'raio-de-fogo'), depois: 13.seconds)
      expect(longe['errors']).to eq('longe demais')

      @sobrevivente.update!(classe: 'fighter')
      sem = pede('caca/atacar', alvo(outro, col: 9, lin: 50).merge(modo: 'truque', truque: 'raio-de-fogo'), depois: 26.seconds)
      expect(sem['errors']).to eq('você não sabe esse truque')
    end

    it 'o Raio de Fogo acende a fogueira montada sem a lasca' do
      Sobreviventes::Inventario.adiciona!(@sobrevivente, 'fogueira-montada' => 1)
      pede('acampamento/colocar', { battle_map_id: @mapa.id, col: 11, lin: 10, item: 'fogueira-montada' })
      sem = pede('acampamento/acender', { battle_map_id: @mapa.id, col: 11, lin: 10 }, depois: 2.seconds)
      expect(sem['errors']).to be_present
      acendeu = pede('acampamento/acender', { battle_map_id: @mapa.id, col: 11, lin: 10, truque: 'raio-de-fogo' }, depois: 4.seconds)
      expect(response).to have_http_status(:ok), acendeu.to_s
      expect(acendeu.dig('acender', 'acendeu')).to be(true)
    end

    it 'a Mão Mágica pega um coletável a até 9 m, não mais, e só o mago' do
      @mapa.garante_blocos!([[0, 0]])
      bloco = @mapa.mapa_blocos.find_by!(bc: 0, bl: 0)
      graveto = { 'id' => 'graveto-1', 'tipo' => 'coletavel', 'coletavel' => 'galhos_no_chao', 'col' => 16, 'lin' => 10 }
      longe = { 'id' => 'graveto-2', 'tipo' => 'coletavel', 'coletavel' => 'galhos_no_chao', 'col' => 30, 'lin' => 10 }
      Sobreviventes::CacaNoMundo.grava!(bloco, bloco.objetos + [graveto, longe], nil)
      pega = ->(id, col) { pede('classe/mao_magica', { battle_map_id: @mapa.id, bc: 0, bl: 0, objeto_id: id, col: col, lin: 10 }, depois: 2.seconds) }

      expect(pega.call('graveto-2', 10)['errors']).to eq('longe demais para a Mão Mágica')
      feito = pega.call('graveto-1', 10)
      expect(response).to have_http_status(:ok), feito.to_s
      expect(feito.dig('coleta', 'ganhou')).to eq('graveto' => 3)
      expect(feito).to include('truque' => 'mao-magica', 'distancia_cel' => 6)

      @sobrevivente.update!(classe: 'fighter')
      expect(pega.call('graveto-2', 29)['errors']).to eq('você não sabe esse truque')
    end
  end

  describe 'as armas da classe na carpintaria da vila' do
    before do
      Sobreviventes::Inventario.adiciona!(@sobrevivente, 'lenha' => 2, 'couro' => 1, 'lasca-de-pedra' => 1, 'fibra' => 2)
      @mapa.garante_blocos!([[0, 0]])
      bloco = @mapa.mapa_blocos.find_by!(bc: 0, bl: 0)
      # R7: as armas são da carpintaria do Tomé (a pegada 3×4 cresce para a direita e para cima do pé)
      carpintaria = { 'id' => 'peca-carpintaria-11-10', 'tipo' => 'peca', 'peca' => Sobreviventes::Termica::CARPINTARIA, 'col' => 11,
                      'lin' => 10, 'posta_em' => 0, 'posta_por' => 0, 'colunas' => 3, 'linhas' => 4, 'rumo' => 'u' }
      Sobreviventes::CacaNoMundo.grava!(bloco, bloco.objetos + [carpintaria], nil)
    end

    def fabrica(receita, col: 10, lin: 10, depois: 1.second)
      pede('coleta/fabricar', { receita: receita, battle_map_id: @mapa.id, col: col, lin: lin }, depois: depois)
    end

    def muda_o_estado(id, estado)
      centro = @mapa.reload.recursos['vila_da_coluna']
      novos = centro['moradores'].map { |m| m['id'] == id ? m.merge('estado' => estado) : m }
      @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => centro.merge('moradores' => novos)))
    end

    it 'a espada de madeira pede o Tomé e o Bruno em casa; sem o Tomé a receita recusa' do
      muda_o_estado('tome', 'trancado')
      recusa = fabrica('espada-de-madeira')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(recusa['errors']).to match(/o Tomé corta a lâmina/)

      muda_o_estado('tome', 'morando')
      feito = fabrica('espada-de-madeira', depois: 2.seconds)
      expect(response).to have_http_status(:created), feito.to_s
      expect(feito.dig('fabricacao', 'receita')).to eq('espada-de-madeira')
    end

    it 'o morador caído ou fugido não conta, e a carpintaria fora do raio da vila também não' do
      muda_o_estado('bruno', 'caido')
      fabrica('espada-de-madeira')
      expect(response).to have_http_status(:unprocessable_entity)
      muda_o_estado('bruno', 'morando')
      fabrica('espada-de-madeira', col: 70, lin: 10, depois: 2.seconds)
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'o cajado pede só o Tomé; a flecha rende 5 por receita' do
      muda_o_estado('bruno', 'trancado')
      cajado = fabrica('cajado-entalhado')
      expect(response).to have_http_status(:created), cajado.to_s
      Sobreviventes::Inventario.adiciona!(@sobrevivente, 'graveto' => 5, 'lasca-de-pedra' => 2, 'fibra' => 1)
      flecha = fabrica('flecha', depois: 60.seconds)
      expect(response).to have_http_status(:created), flecha.to_s
      # a entrega vem pela agenda: a leitura depois do tempo da receita alcança a fabricação
      pede('coleta', metodo: :get, depois: 120.seconds)
      expect(Sobreviventes::Inventario.quantidades(@sobrevivente.reload)).to include('flecha' => 5, 'cajado-entalhado' => 1)
    end
  end
end
