require 'rails_helper'

RSpec.describe 'O servidor do jogo e o mapa dele (DD-138)', type: :request do
  let(:dono) { create(:user) }
  let(:amiga) { create(:user) }
  let(:document) { { alteracoes: { versao: 1, novas: [{ id: 'a', asset: 'arvore_jovem' }], removidas: [], lagos: [{ id: 'lago' }] }, iluminacao: { campo: {} } } }

  def cria(quem = dono, servidor = { semente: 3 })
    post '/api/v1/player/servidores', params: { servidor: servidor }, headers: bearer_headers_for(quem), as: :json
    response.parsed_body['servidor']
  end

  def salva(id, revision, quem, doc = document)
    put "/api/v1/player/servidores/#{id}/mapa", params: { mapa: { revision: revision, document: doc } },
      headers: bearer_headers_for(quem), as: :json
  end

  it 'cria o servidor do dono (pedir de novo devolve o mesmo), com código, e entra pelo código até o limite' do
    servidor = cria
    expect(response).to have_http_status(:created)
    expect(servidor).to include('semente' => 3, 'sou_dono' => true)
    expect(servidor['codigo']).to match(/\A[A-Z2-9]{6}\z/)
    expect(cria['id']).to eq(servidor['id'])
    expect(response).to have_http_status(:ok)

    post '/api/v1/player/servidores/entrar', params: { codigo: servidor['codigo'].downcase.insert(3, '-') },
      headers: bearer_headers_for(amiga), as: :json
    expect(response).to have_http_status(:created)
    get '/api/v1/player/servidores', headers: bearer_headers_for(amiga), as: :json
    expect(response.parsed_body['servidores'].map { |s| [s['id'], s['sou_dono']] }).to eq([[servidor['id'], false]])

    3.times { Servidor.find(servidor['id']).participantes.create!(user: create(:user)) }
    post '/api/v1/player/servidores/entrar', params: { codigo: servidor['codigo'] }, headers: bearer_headers_for(create(:user)), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    post '/api/v1/player/servidores/entrar', params: { codigo: 'ZZZZZZ' }, headers: bearer_headers_for(amiga), as: :json
    expect(response).to have_http_status(:not_found)
  end

  it 'com novo, cria outro mundo do zero e o antigo fica; a lista põe o mais novo da conta primeiro' do
    antigo = cria
    novo = cria(dono, { semente: 3, novo: true })
    expect(response).to have_http_status(:created)
    expect(novo['id']).not_to eq(antigo['id'])
    expect(novo['codigo']).not_to eq(antigo['codigo'])
    expect(cria['id']).to eq(novo['id'])

    get '/api/v1/player/servidores', headers: bearer_headers_for(dono), as: :json
    expect(response.parsed_body['servidores'].map { |s| [s['id'], s['sou_dono']] }).to eq([[novo['id'], true], [antigo['id'], true]])
    expect(Servidor.find(antigo['id']).mundo).to be_present
  end

  it 'o catálogo da criação antes do servidor existir (o mundo nasce no Começar)' do
    get '/api/v1/player/servidores/criacao', headers: bearer_headers_for(dono), as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('matriz_padrao' => [15, 14, 13, 12, 10, 8], 'pericias_na_criacao' => 2)
    expect(Servidor.where(user_id: dono.id)).to be_empty
    get '/api/v1/player/servidores/criacao', as: :json
    expect(response).to have_http_status(:unauthorized)
  end

  it 'guarda um mapa só por servidor: o dono e quem entrou leem e gravam; a revisão velha não sobrescreve' do
    servidor = cria
    Servidor.find(servidor['id']).participantes.create!(user: amiga)
    salva(servidor['id'], 0, dono)
    expect(response).to have_http_status(:ok)
    get "/api/v1/player/servidores/#{servidor['id']}/mapa", headers: bearer_headers_for(amiga), as: :json
    expect(response.parsed_body.dig('mapa', 'document')).to eq(document.deep_stringify_keys)
    expect(response.parsed_body.dig('servidor', 'semente')).to eq(3)

    salva(servidor['id'], 0, amiga, document.merge(iluminacao: { campo: { velho: true } }))
    expect(response).to have_http_status(:conflict)
    # DD-148: a gravação avisa as outras contas pelo canal do servidor, com a revisão nova e quem gravou (sem o documento;
    # o delta da M-12, quando cabe, está no `delta_do_mapa_spec`)
    expect { salva(servidor['id'], 1, amiga) }.to have_broadcasted_to(ServidorMapaChannel.stream_name(servidor['id']))
      .with(hash_including(event: 'mapa_mudou', payload: hash_including(revision: 2), actor_id: amiga.id))
    expect(response).to have_http_status(:ok)
    expect(ServidorMapa.find_by!(servidor_id: servidor['id']).revision).to eq(2)
  end

  it 'esconde o mapa de quem não está no servidor e recusa sem login' do
    servidor = cria
    get "/api/v1/player/servidores/#{servidor['id']}/mapa", headers: bearer_headers_for(amiga), as: :json
    expect(response).to have_http_status(:not_found)
    salva(servidor['id'], 0, amiga)
    expect(response).to have_http_status(:not_found)
    get '/api/v1/player/servidores', as: :json
    expect(response).to have_http_status(:unauthorized)
  end

  # DD-149: o relógio nasce com o servidor e anda no servidor; a edição do mapa acerta o dia e a hora
  it 'nasce com o relógio no dia 180 às 12:00 e manda a âncora com o agora do servidor' do
    servidor = cria
    relogio = servidor['relogio']
    expect(relogio['ancora']).to include('servidor_id' => servidor['id'], 'group_id' => nil, 'fator' => 40,
      'minuto_na_epoca' => (180 * 1440) + 720)
    expect(Time.iso8601(relogio['agora_servidor'])).to be_within(5.seconds).of(Time.current)
    mundo = Servidor.find(servidor['id']).mundo
    expect(mundo.momento_em(mundo.epoca_em + 90.seconds)).to include(dia: 180, hora: 13, minuto_da_hora: 0)
  end

  it 'acerta o dia e a hora pela edição: quem está no servidor, com o aviso às outras contas; os de fora não' do
    servidor = cria
    Servidor.find(servidor['id']).participantes.create!(user: amiga)
    acerta = ->(quem, relogio) { patch "/api/v1/player/servidores/#{servidor['id']}/relogio", params: { relogio: relogio }, headers: bearer_headers_for(quem), as: :json }
    expect { acerta.call(amiga, { dia: 300, hora: 6 }) }.to have_broadcasted_to(ServidorMapaChannel.stream_name(servidor['id']))
      .with(hash_including(event: 'relogio_mudou', actor_id: amiga.id))
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig('servidor', 'relogio', 'ancora', 'minuto_na_epoca')).to eq((300 * 1440) + 360)
    acerta.call(dono, { dia: 480, hora: 6 })
    expect(response).to have_http_status(:unprocessable_entity)
    acerta.call(create(:user), { dia: 1, hora: 1 })
    expect(response).to have_http_status(:not_found)
  end
end
