# frozen_string_literal: true

# O COMANDO IDEMPOTENTE (doc 28, MW1; o plano de confiabilidade §8.1): o POST que traz `X-Comando: <id>` (o front gera um por
# ação) e chega de novo (o retry, o duplo clique, a rede que reenviou) devolve a MESMA resposta sem fazer de novo. A resposta
# fica 10 min, por conta (o token) e id. Sem o cabeçalho, nada muda. Só o 2xx e o 4xx se guardam (o 5xx pode tentar de novo).
# 15/12 (estudo "Dimraeth - Rede e multiplayer", M-05): a corrida de dois pedidos iguais AO MESMO TEMPO também se trava. O
# primeiro RESERVA a chave (`set_nx`, "em andamento"); o igual que chega enquanto ele roda recebe 409 (o cliente tenta de
# novo e então recebe a resposta guardada). O 5xx e a exceção soltam a reserva (pode tentar de novo).
module ComandoIdempotente
  extend ActiveSupport::Concern

  COMANDO = /\A[A-Za-z0-9_-]{8,64}\z/
  VALIDADE_S = 600
  # a reserva de quem está rodando: o seguro se o processo morrer no meio
  RESERVA_S = 30
  EM_ANDAMENTO = '{"em_andamento":true}'

  included do
    around_action :comando_idempotente, unless: -> { request.get? || request.head? }
  end

  private

  # o id do comando deste pedido (nil sem o cabeçalho ou inválido): vai no evento publicado
  def comando_atual
    id = request.headers['X-Comando'].to_s
    COMANDO.match?(id) ? id : nil
  end

  def comando_idempotente
    id = comando_atual
    return yield unless id

    chave = "comando/#{Digest::SHA256.hexdigest(request.headers['Authorization'].to_s)[0, 24]}/#{id}"
    armazem = Servidores::Eventos::Armazem
    unless armazem.set_nx(chave, EM_ANDAMENTO, ex: RESERVA_S)
      salvo = JSON.parse(armazem.get(chave) || EM_ANDAMENTO)
      response.headers['X-Comando-Repetido'] = '1'
      return render(json: { errors: 'o mesmo comando ainda está em andamento' }, status: :conflict) if salvo['em_andamento']

      return render(json: salvo['corpo'], status: salvo['status'])
    end

    begin
      yield
    rescue StandardError
      armazem.del_se(chave, EM_ANDAMENTO)
      raise
    end
    return armazem.del_se(chave, EM_ANDAMENTO) unless response.status < 500

    corpo = begin
      JSON.parse(response.body)
    rescue JSON::ParserError
      nil
    end
    Servidores::Eventos::Armazem.set(chave, { status: response.status, corpo: corpo }.to_json, ex: VALIDADE_S)
  end
end
