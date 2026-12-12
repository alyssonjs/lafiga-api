# frozen_string_literal: true

require 'rails_helper'

# O clima da vila pela API (L1.9): o de agora, o que faz nas tarefas e o previsto de hoje e de amanhã. O critério do
# roadmap pelo caminho do jogo: mesma semente, mesmo clima; `dev/avancar` → chove.
RSpec.describe 'Api::V1::Player::GroupClimaController', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:dono)     { create(:user) }
  let(:jogador)  { create(:user) }
  let(:estranho) { create(:user) }
  let(:group)    { create(:group, dm_user: dono) }
  let!(:pc)      { create(:character, user: jogador, group: group) }
  # o 1º dia do outono (o dia 240), às 2h, no fator 40: 1 min de jogo = 1,5 s real
  let(:m0)       { 345_720 }
  let(:inicio)   { Time.utc(2026, 10, 9, 12) }
  let!(:mundo)   { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: m0, fator: 40) }
  let(:base)     { "/api/v1/player/groups/#{group.id}/vila" }

  def pede(verbo, caminho, user, corpo = nil, real: inicio + 3.seconds)
    travel_to(real) { send(verbo, caminho, params: corpo, headers: bearer_headers_for(user), as: :json) }
    response.parsed_body
  end

  it 'quem não é do grupo recebe 404; quem não entrou na vila, 403; o grupo sem relógio, 422' do
    expect(pede(:get, "#{base}/clima", estranho)['errors']).to eq('Not found')
    expect(response).to have_http_status(:not_found)
    pede(:post, "#{base}/entrar", jogador) # cria a vila (com a semente) e entra
    expect(pede(:get, "#{base}/clima", dono)['errors']).to eq('entre na vila primeiro')
    expect(response).to have_http_status(:forbidden)

    sem_relogio = create(:group, dm_user: dono)
    create(:character, user: jogador, group: sem_relogio)
    pede(:post, "/api/v1/player/groups/#{sem_relogio.id}/vila/entrar", jogador)
    expect(pede(:get, "/api/v1/player/groups/#{sem_relogio.id}/vila/clima", jogador)['errors']).to eq('o grupo ainda não tem relógio')
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'lê o de agora, as tarefas, o próximo e os dois dias; marca a agenda uma vez só' do
    pede(:post, "#{base}/entrar", jogador)
    vila = group.reload.vila
    expect(vila.semente).to eq(11)

    corpo = pede(:get, "#{base}/clima", jogador)
    expect(response).to have_http_status(:ok)
    clima = corpo['clima']
    expect(clima).to include('minuto' => m0 + 2, 'semente' => 11, 'versao' => 1, 'dia' => 239, 'dia_da_chegada' => 240)
    expect(clima['atual']).to include('chuva' => 'nenhuma', 'vento_forte' => false, 'tipo' => 'firme')
    expect(clima['tarefas']['ao_ar_livre']).to include('mod_cd' => 0, 'rendimento_pct' => 100, 'molha' => false)
    expect(clima['dias'].map { |d| d['dia'] }).to eq([239, 240])
    expect(clima['dias'].last).to include('primeira_noite' => true)
    expect(clima['dias'].last['chances']).to include('chuva', 'forte', 'segunda', 'vento')
    expect(clima['proximo']).to be_present

    marcados = mundo.eventos.where(tipo: 'clima').count
    pede(:get, "#{base}/clima", jogador, real: inicio + 9.seconds)
    expect(mundo.eventos.where(tipo: 'clima').count).to eq(marcados)
  end

  it 'mesma semente, mesmo clima: duas vilas de grupos diferentes leem os mesmos dias' do
    outro = create(:group, dm_user: dono)
    create(:character, user: jogador, group: outro)
    create(:mundo, group: outro, epoca_em: inicio, minuto_na_epoca: m0, fator: 40)
    pede(:post, "#{base}/entrar", jogador)
    pede(:post, "/api/v1/player/groups/#{outro.id}/vila/entrar", jogador)

    a = pede(:get, "#{base}/clima", jogador)['clima']
    b = pede(:get, "/api/v1/player/groups/#{outro.id}/vila/clima", jogador)['clima']
    expect(b['dias']).to eq(a['dias'])
    expect(b['proximo']).to eq(a['proximo'])
  end

  it 'dev/avancar → chove: 20 h depois (as 22h do dia 240) a primeira noite molha, no clima e no acampamento' do
    pede(:post, "#{base}/entrar", jogador)
    Sobreviventes::Cria.call(vila: group.reload.vila, user: jogador, nome: 'Ana', raca: 'human', sub_raca: 'standard',
                             atributos: { 'str' => 15, 'dex' => 14, 'con' => 10, 'int' => 12, 'wis' => 13, 'cha' => 8 },
                             pericias: %w[athletics survival], antecedente: 'acolyte',
                             bonus: { 'modo' => '2-1', 'atributos' => %w[int cha] }, agora: inicio + 3.seconds)
    expect(group.vila.reload.dia_da_chegada).to eq(240)
    antes = pede(:get, "#{base}/clima", jogador)['clima']
    expect(antes['atual']).to include('chuva' => 'nenhuma')

    pede(:post, "/api/v1/dev/mundos/#{mundo.id}/avancar", jogador, { horas: 20 }, real: inicio + 4.seconds)
    expect(response).to have_http_status(:ok)

    depois = pede(:get, "#{base}/clima", jogador, real: inicio + 5.seconds)['clima']
    expect(depois['minuto']).to be_between(m0 + 1200, m0 + 1205) # 22h do dia 240
    expect(depois['atual']).to include('chuva' => 'fraca', 'vento_forte' => false, 'tipo' => 'chuva_fraca')
    expect(depois['tarefas']['ao_ar_livre']).to include('molha' => true)
    expect(depois['tarefas']['coberto']).to include('molha' => false)

    acampamento = pede(:get, "#{base}/acampamento", jogador, real: inicio + 6.seconds)['acampamento']
    expect(acampamento['clima']).to include('chuva' => 'fraca')
    expect(acampamento).to include('molhado' => true)
  end

  # A revisão do L1.9 (achados 3 e 4). O dia 239 com os dados forçados: uma chuva fraca das 0h às 4h do dia 240, em curso
  # no GET (as 2h); a primeira noite (o 240) lê os mesmos dados.
  describe 'a chuva que já começou' do
    let(:zero_hora) { 240 * 1440 }

    before { allow(Mundo::Agenda::Clima).to receive(:dados_do_dia).and_return([1, 100, 85, 100, 100, 100, 1, 1, 1, 1]) }

    it 'REGRESSAO: o episódio em curso que o GET marca vale na resposta' do
      pede(:post, "#{base}/entrar", jogador)
      clima = pede(:get, "#{base}/clima", jogador)['clima']
      expect(clima['dias'].first['episodios'].first).to include('inicio' => zero_hora, 'fim' => zero_hora + 240, 'chuva' => 'fraca')
      expect(clima['atual']).to include('chuva' => 'fraca', 'tipo' => 'chuva_fraca', 'desde' => zero_hora, 'ate' => zero_hora + 240)
    end

    it 'REGRESSAO: a agenda atrasada (mais que o limite da leitura) vem dita na resposta' do
      pede(:post, "#{base}/entrar", jogador)
      limite = Api::V1::Player::GroupClimaController::LIMITE_POR_LEITURA
      limite.times { |i| Mundo::Agenda::Marca.call(mundo, minuto: zero_hora - 60, tipo: 'sino', chave: "sino:atraso-#{i}") }

      corpo = pede(:get, "#{base}/clima", jogador)
      expect(response).to have_http_status(:ok)
      expect(corpo['agenda']).to eq('processados' => limite, 'em_dia' => false)
      expect(corpo['clima']['atual']).to include('tipo' => 'firme') # a chuva das 0h ainda não correu

      depois = pede(:get, "#{base}/clima", jogador, real: inicio + 4.seconds)
      expect(depois['agenda']).to include('em_dia' => true)
      expect(depois['clima']['atual']).to include('tipo' => 'chuva_fraca')
    end
  end
end
