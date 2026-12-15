# frozen_string_literal: true

require 'rails_helper'

# A vila do SERVIDOR (o resto do DD-138, DD-150): as mesmas rotas da vila do grupo em `servidores/:id/vila/…`; o dono
# sai do `servidor_id` (`DonoDaVila`), a vila nasce na primeira entrada com a semente do servidor.
RSpec.describe 'A vila do servidor', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:dono)     { create(:user) }
  let(:amiga)    { create(:user) }
  let(:estranho) { create(:user) }
  let(:servidor) do
    s, = Servidores::Cria.call(user: dono, semente: 7)
    s.participantes.create!(user: amiga)
    s
  end
  let(:base) { "/api/v1/player/servidores/#{servidor.id}/vila" }

  def pede(verbo, caminho, user)
    send(verbo, caminho, headers: bearer_headers_for(user), as: :json)
    response.parsed_body
  end

  it 'entrar cria a vila do servidor com a semente dele (201, depois 200); a amiga entra na mesma' do
    expect(pede(:get, base, dono)).to include('vila' => nil, 'participante' => false)

    corpo = pede(:post, "#{base}/entrar", dono)
    expect(response).to have_http_status(:created)
    expect(corpo['vila']).to include('servidor_id' => servidor.id, 'group_id' => nil)
    expect(servidor.reload.vila.semente).to eq(7)

    pede(:post, "#{base}/entrar", dono)
    expect(response).to have_http_status(:ok)
    pede(:post, "#{base}/entrar", amiga)
    expect(response).to have_http_status(:created)
    expect(Vila.where(servidor: servidor).count).to eq(1)
    expect(pede(:get, base, amiga)['vila']['participantes'].map { |p| p['user_id'] }).to eq([dono.id, amiga.id])
  end

  it 'o relógio é o do servidor; quem não é do servidor recebe 404' do
    pede(:post, "#{base}/entrar", dono)
    pede(:get, "#{base}/clima", dono)
    expect(response).to have_http_status(:ok)

    [[:get, base], [:post, "#{base}/entrar"], [:get, "#{base}/clima"]].each do |verbo, caminho|
      pede(verbo, caminho, estranho)
      expect(response).to have_http_status(:not_found)
    end
  end

  it 'uma vila tem um dono só: o grupo ou o servidor' do
    vila = Vila.new(nome: 'x', group: create(:group), servidor: servidor)
    expect(vila).not_to be_valid
    expect(Vila.new(nome: 'x')).not_to be_valid
  end

  # O passo 2b (DD-151): a CASCA do mundo do servidor, o `BattleMap` em blocos que nasce com a vila; o bloco nasce
  # vazio quando alguém põe algo nele, e quem é do servidor lê os blocos
  context 'a casca do mundo' do
    before { Sobreviventes::CatalogoDaColeta.semeia! }

    def entra!(user, nome)
      pede(:post, "#{base}/entrar", user)
      create(:sobrevivente, vila: servidor.reload.vila, user: user, nome: nome)
    end

    def pede_com(verbo, caminho, user, corpo)
      send(verbo, caminho, params: corpo, headers: bearer_headers_for(user), **(verbo == :get ? {} : { as: :json }))
      response.parsed_body
    end

    it 'entrar cria a casca 1000 × 1000 na semente do servidor, sem blocos; a lista dos servidores dá o id' do
      pede(:post, "#{base}/entrar", dono)
      mapa = servidor.reload.mapa_em_blocos
      expect(mapa).to have_attributes(width: 1000, height: 1000, semente: 7, armazenamento: 'blocos', user_id: dono.id)
      expect(mapa.mapa_blocos.count).to eq(0)
      pede(:post, "#{base}/entrar", amiga)
      expect(BattleMap.where(servidor_id: servidor.id).count).to eq(1)

      servidores = pede(:get, '/api/v1/player/servidores', amiga)['servidores']
      expect(servidores.find { |x| x['id'] == servidor.id }).to include('mapa_em_blocos_id' => mapa.id)
    end

    it 'o graveto posto num bloco nunca criado: a amiga vê e coleta; o estranho não lê os blocos' do
      entra!(dono, 'Ana')
      entra!(amiga, 'Bia')
      mapa = servidor.reload.mapa_em_blocos
      galhos = pede_com(:post, "#{base}/coleta/por", dono, battle_map_id: mapa.id, col: 130, lin: 70, coletavel: 'galhos_no_chao')
      expect(response).to have_http_status(:created)
      expect(mapa.mapa_blocos.pluck(:bc, :bl)).to eq([[130 / MapaBloco::LADO, 70 / MapaBloco::LADO]])

      bc, bl = mapa.mapa_blocos.pick(:bc, :bl)
      blocos = "/api/v1/player/battle_maps/#{mapa.id}/blocos"
      bloco = pede_com(:get, blocos, amiga, bc: bc, bl: bl)['blocos'].find { |b| b['bc'] == bc && b['bl'] == bl }
      expect(bloco['objetos'].map { |o| o['id'] }).to eq([galhos['objeto']['id']])
      pede_com(:get, blocos, estranho, bc: bc, bl: bl)
      expect(response).to have_http_status(:forbidden)

      corpo = pede_com(:post, "#{base}/coleta/coletar", amiga, battle_map_id: mapa.id, bc: bc, bl: bl, objeto_id: galhos['objeto']['id'])
      expect(response).to have_http_status(:ok)
      expect(corpo['coleta']).to include('ganhou' => { 'graveto' => 3 })
    end

    # doc 28, MW1: a coleta vira um evento do mundo, e o mesmo `X-Comando` repetido não coleta duas vezes
    it 'coletar publica o evento do mundo uma vez só; o X-Comando repetido devolve a mesma resposta' do
      Servidores::Eventos::Armazem.limpa!
      entra!(dono, 'Ana')
      ana = entra!(amiga, 'Bia')
      mapa = servidor.reload.mapa_em_blocos
      galhos = pede_com(:post, "#{base}/coleta/por", dono, battle_map_id: mapa.id, col: 130, lin: 70, coletavel: 'galhos_no_chao')
      bc, bl = mapa.mapa_blocos.pick(:bc, :bl)
      corpo = { battle_map_id: mapa.id, bc: bc, bl: bl, objeto_id: galhos['objeto']['id'] }
      cabecalho = bearer_headers_for(amiga).merge('X-Comando' => 'coleta-0001')

      expect {
        post "#{base}/coleta/coletar", params: corpo, headers: cabecalho, as: :json
      }.to have_broadcasted_to("servidor_eventos_#{servidor.id}").with { |msg|
        payload = (msg['payload'] || msg[:payload]).with_indifferent_access
        expect(payload).to include(v: 1, tipo: 'coletado', conta: amiga.id, comando: 'coleta-0001')
        expect(payload[:dados].with_indifferent_access).to include(battle_map_id: mapa.id, objeto_id: galhos['objeto']['id'])
      }
      expect(response).to have_http_status(:ok)
      primeira = response.parsed_body
      graveto = Sobreviventes::Inventario.quantidades(ana)['graveto']

      expect {
        post "#{base}/coleta/coletar", params: corpo, headers: cabecalho, as: :json
      }.not_to have_broadcasted_to("servidor_eventos_#{servidor.id}")
      expect(response).to have_http_status(:ok)
      expect(response.headers['X-Comando-Repetido']).to eq('1')
      expect(response.parsed_body).to eq(primeira)
      expect(Sobreviventes::Inventario.quantidades(ana)['graveto']).to eq(graveto)

      # outro comando no mesmo objeto: o servidor recusa (já coletado), sem evento
      post "#{base}/coleta/coletar", params: corpo, headers: bearer_headers_for(amiga).merge('X-Comando' => 'coleta-0002'), as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(Servidores::Eventos.versao(servidor)).to eq(1)
    end

    # estudo de rede, M-05: o igual que chega com o primeiro ainda rodando é 409 (nada roda duas vezes)
    it 'o X-Comando igual com o primeiro em andamento recebe 409 e não coleta' do
      Servidores::Eventos::Armazem.limpa!
      entra!(dono, 'Ana')
      ana = entra!(amiga, 'Bia')
      mapa = servidor.reload.mapa_em_blocos
      galhos = pede_com(:post, "#{base}/coleta/por", dono, battle_map_id: mapa.id, col: 130, lin: 70, coletavel: 'galhos_no_chao')
      bc, bl = mapa.mapa_blocos.pick(:bc, :bl)
      corpo = { battle_map_id: mapa.id, bc: bc, bl: bl, objeto_id: galhos['objeto']['id'] }
      auth = bearer_headers_for(amiga)
      chave = "comando/#{Digest::SHA256.hexdigest(auth['Authorization'].to_s)[0, 24]}/coleta-0003"
      Servidores::Eventos::Armazem.set_nx(chave, ComandoIdempotente::EM_ANDAMENTO, ex: 30)
      antes = Sobreviventes::Inventario.quantidades(ana)['graveto'].to_i

      post "#{base}/coleta/coletar", params: corpo, headers: auth.merge('X-Comando' => 'coleta-0003'), as: :json
      expect(response).to have_http_status(:conflict)
      expect(Sobreviventes::Inventario.quantidades(ana)['graveto'].to_i).to eq(antes)
    end

    it 'a fogueira montada se coloca num bloco nunca criado' do
      ana = entra!(dono, 'Ana')
      mapa = servidor.reload.mapa_em_blocos
      Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1)
      corpo = pede_com(:post, "#{base}/acampamento/colocar", dono, battle_map_id: mapa.id, col: 205, lin: 5, item: 'fogueira-montada')
      expect(response).to have_http_status(:created)
      expect(corpo['colocou']['peca']).to include('peca' => 'fogueira_apagada')
      expect(mapa.mapa_blocos.count).to eq(1)

      # o passo 2c (DD-152): a página informa a célula do pé, e o servidor sabe quem está ao fogo
      pede_com(:post, "#{base}/acampamento/posicao", dono, battle_map_id: mapa.id, col: 206, lin: 5)
      expect(response).to have_http_status(:ok)
      expect(ana.reload.posicao).to include('battle_map_id' => mapa.id, 'col' => 206, 'lin' => 5)
    end
    # L1.15a (DD-178): o primeiro dia de ponta a ponta, só pelas rotas do servidor; as receitas andam em segundos reais
    it 'coletar, fabricar a lasca, a lança e a fogueira, vestir a lança, colocar a fogueira e acender com a lasca' do
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(15)
      inicio = Time.utc(2026, 10, 19, 12)
      em = ->(s, &bloco) { travel_to(inicio + s, &bloco) }
      ana = em.call(0) { entra!(dono, 'Ana') }
      mapa = servidor.reload.mapa_em_blocos

      # o que o chão dá: 3 × 2 pedras, 3 × 3 gravetos, 3 fibras (duas lascas: a da lança e a que acende)
      { 'pedras_soltas' => 3, 'galhos_no_chao' => 3, 'arbusto' => 1 }.each_with_index do |(coletavel, n), i|
        n.times do |j|
          posto = em.call(1) { pede_com(:post, "#{base}/coleta/por", dono, battle_map_id: mapa.id, col: 10 + j, lin: 10 + i, coletavel: coletavel) }
          expect(response).to have_http_status(:created), posto.to_s
          objeto = posto['objeto']
          em.call(2) { pede_com(:post, "#{base}/coleta/coletar", dono, battle_map_id: mapa.id, bc: 0, bl: 0, objeto_id: objeto['id']) }
          expect(response).to have_http_status(:ok)
        end
      end
      expect(Sobreviventes::Inventario.quantidades(ana)).to include('pedra' => 6, 'graveto' => 9, 'fibra' => 3)

      %w[lasca-de-pedra lanca-de-pedra fogueira-montada lasca-de-pedra].each_with_index do |receita, i|
        em.call(10 + i * 60) { pede_com(:post, "#{base}/coleta/fabricar", dono, receita: receita) }
        expect(response).to have_http_status(:created), "#{receita}: #{response.body}"
      end
      em.call(300) { pede_com(:get, "#{base}/coleta", dono, {}) }
      expect(Sobreviventes::Inventario.quantidades(ana))
        .to include('lasca-de-pedra' => 1, 'lanca-de-pedra' => 1, 'fogueira-montada' => 1, 'graveto' => 2, 'fibra' => 2)

      vestiu = em.call(301) { pede_com(:post, "#{base}/sobrevivente/vestir", dono, api_index: 'lanca-de-pedra', casa: 'main_hand') }
      expect(vestiu['equipamento']).to eq([{ 'item_id' => Item.find_by!(api_index: 'lanca-de-pedra').id, 'api_index' => 'lanca-de-pedra', 'casa' => 'main_hand', 'queima_ate' => nil }])

      em.call(302) { pede_com(:post, "#{base}/acampamento/colocar", dono, battle_map_id: mapa.id, col: 20, lin: 20, item: 'fogueira-montada') }
      expect(response).to have_http_status(:created)
      acendeu = em.call(303) { pede_com(:post, "#{base}/acampamento/acender", dono, battle_map_id: mapa.id, col: 20, lin: 20) }
      expect(acendeu['acender']).to include('acendeu' => true)
      # a lasca é ferramenta (não se gasta); a lança segue na mão e na mochila
      expect(Sobreviventes::Inventario.quantidades(ana)).to include('lasca-de-pedra' => 1, 'lanca-de-pedra' => 1)
      expect(em.call(304) { pede_com(:get, "#{base}/sobrevivente", dono, {}) }.dig('sobrevivente', 'equipamento').pluck('casa')).to eq(['main_hand'])
    end

    # DD-153: a página do dono manda o chão do gerador (a água, a zona, a colisão) e o servidor passa a conferir a água
    context 'o chão do gerador' do
      let(:chao) { "/api/v1/player/servidores/#{servidor.id}/chao" }

      def com_riacho(mapa, bc, bl, col, lin)
        grades = MapaBloco.terreno_vazio(mapa, bc, bl)['grades']
        bytes = Base64.strict_decode64(grades['agua']).bytes
        bytes[lin * MapaBloco::LADO + col] = MapaBloco::VOCABULARIO_DAS_GRADES['agua'].index('riacho')
        grades.merge('agua' => Base64.strict_encode64(bytes.pack('C*')))
      end

      it 'o dono sobe a água sem perder o graveto; a amiga bebe no riacho; as assinaturas dizem o que o servidor tem' do
        entra!(dono, 'Ana')
        entra!(amiga, 'Bia')
        mapa = servidor.reload.mapa_em_blocos
        pede_com(:post, "#{base}/coleta/por", dono, battle_map_id: mapa.id, col: 1, lin: 1, coletavel: 'galhos_no_chao')
        grades = com_riacho(mapa, 0, 0, 3, 4)

        corpo = pede_com(:put, chao, dono, versao_do_gerador: 7, entrada: { col: 20, lin: 20 },
                                            blocos: [{ bc: 0, bl: 0, grades: grades }, { bc: 1, bl: 0, grades: MapaBloco.terreno_vazio(mapa, 1, 0)['grades'] }])
        expect(response).to have_http_status(:ok)
        # DD-154: a zona vazia (a moldura) não tem densidade, mas a clareira da entrada ganha o mínimo da primeira noite
        minimo = Servidores::Recursos::CLAREIRA['minimo'].values.sum
        expect(corpo['chao']).to include('gravados' => 2, 'iguais' => 0, 'semeados' => minimo)
        expect(mapa.reload).to have_attributes(versao_do_gerador: 7, semente: 7)
        expect(mapa.recursos).to include('entrada' => { 'col' => 20, 'lin' => 20 })
        expect(mapa.mapa_blocos.find_by(bc: 0, bl: 0).objetos.size).to eq(1 + minimo)

        assinaturas = pede_com(:get, chao, dono, {})['chao']['assinaturas']
        expect(assinaturas['0,0']).to eq(Digest::SHA256.hexdigest(%w[agua chao colisao nivel via zona].map { |g| grades[g] }.join('|')))
        expect(pede_com(:put, chao, dono, blocos: [{ bc: 0, bl: 0, grades: grades }])['chao']).to include('gravados' => 0, 'iguais' => 1)

        beber = pede_com(:post, "#{base}/coleta/agua", amiga, battle_map_id: mapa.id, col: 3, lin: 4, acao: 'beber')
        expect(response).to have_http_status(:ok)
        expect(beber['agua']).to include('ml' => 500)
      end

      it 'só o dono manda: a amiga recebe 403, o estranho 404; a grade torta dá 422 e não grava' do
        entra!(dono, 'Ana')
        entra!(amiga, 'Bia')
        mapa = servidor.reload.mapa_em_blocos
        pede_com(:put, chao, amiga, blocos: [{ bc: 0, bl: 0, grades: MapaBloco.terreno_vazio(mapa, 0, 0)['grades'] }])
        expect(response).to have_http_status(:forbidden)
        pede_com(:get, chao, estranho, {})
        expect(response).to have_http_status(:not_found)

        torta = MapaBloco.terreno_vazio(mapa, 0, 0)['grades'].merge('agua' => Base64.strict_encode64('x'))
        pede_com(:put, chao, dono, blocos: [{ bc: 0, bl: 0, grades: torta }])
        expect(response).to have_http_status(:unprocessable_entity)
        pede_com(:put, chao, dono, blocos: [{ bc: 25, bl: 0, grades: torta }])
        expect(response).to have_http_status(:unprocessable_entity)
        expect(mapa.mapa_blocos.count).to eq(0)
      end
    end
  end
end
