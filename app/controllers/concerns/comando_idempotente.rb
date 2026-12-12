# frozen_string_literal: true

# O COMANDO IDEMPOTENTE (doc 28, MW1; o plano de confiabilidade §8.1): o POST que traz `X-Comando: <id>` (o front gera um por
# ação) e chega de novo (o retry, o duplo clique, a rede que reenviou) devolve a MESMA resposta sem fazer de novo. A resposta
# fica 10 min, por conta (o token) e id. Sem o cabeçalho, nada muda. Só o 2xx e o 4xx se guardam (o 5xx pode tentar de novo).
# A corrida de dois pedidos iguais AO MESMO TEMPO não se trava aqui: o cliente manda um por vez (o `acaoComEspera`, MW2).
module ComandoIdempotente
  extend ActiveSupport::Concern

  COMANDO = /\A[A-Za-z0-9_-]{8,64}\z/
  VALIDADE_S = 600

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
    guardado = Servidores::Eventos::Armazem.get(chave)
    if guardado
      salvo = JSON.parse(guardado)
      response.headers['X-Comando-Repetido'] = '1'
      return render(json: salvo['corpo'], status: salvo['status'])
    end

    yield
    return unless response.status < 500

    corpo = begin
      JSON.parse(response.body)
    rescue JSON::ParserError
      nil
    end
    Servidores::Eventos::Armazem.set(chave, { status: response.status, corpo: corpo }.to_json, ex: VALIDADE_S)
  end
end
