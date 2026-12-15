# frozen_string_literal: true

module Servidores
  # OS EVENTOS DO MUNDO (doc 28, MW1): o que muda no servidor e os outros precisam ver (a coleta, a fogueira, o bicho, o
  # combate) sai por um canal só, o `ServidorEventosChannel`, um stream por servidor e por mapa (o `mundo` ou `area:<id>`,
  # o mesmo da presença). Cada evento leva a VERSÃO do stream (`v`, de 1 em 1): o cliente aplica em ordem e, se pular um
  # número (ou o número voltar: o contador recomeçou), pede o SNAPSHOT. O `comando` é o `X-Comando` do POST que causou o
  # evento (quem mandou reconhece o seu e não aplica duas vezes).
  #
  # A versão mora no Redis (`REDIS_URL`, o dev e a produção); sem ele (o teste), num contador do processo. Ela não precisa
  # durar: o cliente trata a volta do número como "relê o snapshot".
  module Eventos
    TIPO = /\A[a-z][a-z0-9_]{0,39}\z/
    BYTES_DOS_DADOS = 16_384

    module_function

    def stream_name(servidor_or_id, mapa = 'mundo')
      id = servidor_or_id.respond_to?(:id) ? servidor_or_id.id : servidor_or_id
      mapa.nil? || mapa == 'mundo' ? "servidor_eventos_#{id}" : "servidor_eventos_#{id}:#{mapa}"
    end

    # publica e devolve o envelope; tipo inválido ou dados grandes demais levantam (é bug de quem chamou)
    def publica(servidor, tipo, dados = {}, conta: nil, comando: nil, mapa: 'mundo')
      raise ArgumentError, "tipo inválido: #{tipo.inspect}" unless TIPO.match?(tipo.to_s)
      raise ArgumentError, 'dados grandes demais' if dados.to_json.bytesize > BYTES_DOS_DADOS

      envelope = {
        event: 'evento',
        payload: {
          v: Armazem.incr(chave_da_versao(servidor, mapa)), tipo: tipo.to_s, dados: dados,
          conta: conta.respond_to?(:id) ? conta.id : conta, comando: comando.presence,
          ts: (Time.current.to_f * 1000).round,
        },
      }
      ActionCable.server.broadcast(stream_name(servidor, mapa), envelope)
      envelope
    end

    def versao(servidor, mapa = 'mundo')
      Armazem.get(chave_da_versao(servidor, mapa)).to_i
    end

    # o estado vivo do stream para quem assina ou pulou um número. MW1: só a versão; cada fase põe a sua parte em `estado`
    # (MW2 as fogueiras e o que foi coletado, MW3 os bichos, MW5 o encontro).
    def snapshot(servidor, mapa = 'mundo')
      { v: versao(servidor, mapa), mapa: mapa, servidor_id: servidor.id, estado: estado_do_snapshot(servidor, mapa) }
    end

    # o que o snapshot leva por fase: os bichos dos mapas online (MW3), os encontros abertos (MW5) e o relógio (MW6)
    def estado_do_snapshot(servidor, mapa)
      unless mapa.nil? || mapa == 'mundo'
        return { relogio: Relogio.do_servidor(servidor), encontros: Encontros.do_servidor(servidor.id, mapa) }
      end

      { bichos: Bichos.estado_do_servidor(servidor.id), relogio: Relogio.do_servidor(servidor),
        encontros: Encontros.do_servidor(servidor.id) }
    end

    def chave_da_versao(servidor, mapa)
      id = servidor.respond_to?(:id) ? servidor.id : servidor
      "servidor_eventos/v/#{id}/#{mapa || 'mundo'}"
    end

    # o Redis quando há (o mesmo do `SessionFeed::RateLimit`); sem ele, um Hash do processo com trava
    module Armazem
      @memoria = {}
      @trava = Mutex.new
      # a trava de `com_trava` não veio a tempo
      class Ocupado < StandardError; end
      DEL_SE_IGUAL = "if redis.call('get', KEYS[1]) == ARGV[1] then return redis.call('del', KEYS[1]) else return 0 end"

      class << self
        def incr(chave)
          return redis.incr(chave) if redis?

          @trava.synchronize { @memoria[chave] = @memoria[chave].to_i + 1 }
        end

        def get(chave)
          return redis.get(chave) if redis?

          @trava.synchronize { valor_vivo(chave) }
        end

        # grava com validade (segundos)
        def set(chave, valor, ex:)
          return redis.set(chave, valor, ex: ex) if redis?

          @trava.synchronize { @memoria[chave] = [valor, Process.clock_gettime(Process::CLOCK_MONOTONIC) + ex] }
        end

        def del(chave)
          return redis.del(chave) if redis?

          @trava.synchronize { @memoria.delete(chave) }
        end

        # grava só se a chave não existe (a reserva); devolve true se gravou
        def set_nx(chave, valor, ex:)
          return redis.set(chave, valor, ex: ex, nx: true) == true if redis?

          @trava.synchronize do
            next false unless valor_vivo(chave).nil?

            @memoria[chave] = [valor, Process.clock_gettime(Process::CLOCK_MONOTONIC) + ex]
            true
          end
        end

        # apaga só se o valor ainda é o esperado (a trava devolvida por quem a tem, não pela de outro que a pegou depois)
        def del_se(chave, valor)
          return redis.eval(DEL_SE_IGUAL, keys: [chave], argv: [valor]).to_i == 1 if redis?

          @trava.synchronize { valor_vivo(chave) == valor ? !@memoria.delete(chave).nil? : false }
        end

        # (estudo de rede, M-05) a TRAVA curta de uma chave entre os workers do Puma: o leia-modifica-grava do encontro
        # (passo, assume, conjura, fim…) passa um de cada vez. Espera até `espera` s; não pegou → `Ocupado`. A validade
        # (`ex`) é o seguro de quem morreu com ela na mão.
        def com_trava(chave, ex: 5, espera: 3)
          dono = SecureRandom.hex(8)
          limite = Process.clock_gettime(Process::CLOCK_MONOTONIC) + espera
          until set_nx("#{chave}/trava", dono, ex: ex)
            raise Ocupado, chave if Process.clock_gettime(Process::CLOCK_MONOTONIC) > limite

            sleep 0.02
          end
          begin
            yield
          ensure
            del_se("#{chave}/trava", dono)
          end
        end

        # (estudo de rede, M-02) o hash com validade: a presença de cada conta num mapa (um campo por conta)
        def hset(chave, campo, valor, ex:)
          if redis?
            redis.multi do |m|
              m.hset(chave, campo.to_s, valor)
              m.expire(chave, ex)
            end
            return
          end

          @trava.synchronize do
            hash = valor_vivo(chave)
            hash = {} unless hash.is_a?(Hash)
            hash[campo.to_s] = valor
            @memoria[chave] = [hash, Process.clock_gettime(Process::CLOCK_MONOTONIC) + ex]
          end
        end

        def hgetall(chave)
          return redis.hgetall(chave) if redis?

          @trava.synchronize { (valor_vivo(chave) || {}).dup }
        end

        def hdel(chave, campo)
          return redis.hdel(chave, campo.to_s) if redis?

          @trava.synchronize { valor_vivo(chave)&.delete(campo.to_s) }
        end

        # só o teste
        def limpa!
          @trava.synchronize { @memoria.clear }
        end

        private

        def valor_vivo(chave)
          valor = @memoria[chave]
          return valor unless valor.is_a?(Array)
          return valor[0] if valor[1] > Process.clock_gettime(Process::CLOCK_MONOTONIC)

          @memoria.delete(chave)
          nil
        end

        def redis?
          ENV['REDIS_URL'].to_s.present? && !Rails.env.test?
        end

        def redis
          @redis ||= Redis.new(url: ENV.fetch('REDIS_URL'))
        end
      end
    end
  end
end
