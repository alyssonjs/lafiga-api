# frozen_string_literal: true

module Servidores
  # Criar o servidor (DD-138). Sem `novo`, se a conta já é dona de um, devolve o mais novo (a página pode pedir de novo sem
  # duplicar); com `novo` (20/10: o "Começar um mundo novo" do zero), cria outro e os antigos ficam. O código sai sorteado;
  # a colisão (rara) sorteia outro.
  #
  # Devolve `[servidor, criado?]`.
  module Cria
    module_function

    TENTATIVAS = 5

    def call(user:, semente:, nome: nil, novo: false)
      TENTATIVAS.times do
        existente = novo ? nil : Servidor.where(user_id: user.id).order(id: :desc).first
        return [existente, false] if existente

        servidor = Servidor.new(dono: user, semente: semente, codigo: Servidor.codigo_novo,
          nome: nome.presence || "Servidor de #{user.username.presence || user.name}")
        begin
          return [servidor, true] if salva_com_relogio(servidor)
        rescue ActiveRecord::RecordNotUnique
          next
        end
        raise ActiveRecord::RecordInvalid, servidor unless repetido?(servidor, :codigo)
      end
      raise ActiveRecord::RecordNotUnique, 'nenhum código livre'
    end

    # o servidor nasce com o relógio (DD-149): o dia 180 às 12:00, andando desde agora; e com a casca do mundo (DD-151)
    def salva_com_relogio(servidor)
      Servidor.transaction do
        raise ActiveRecord::Rollback unless servidor.save

        servidor.create_mundo!(epoca_em: Time.current, minuto_na_epoca: Mundo::MINUTO_INICIAL_DO_SERVIDOR, fator: Mundo::FATOR_PADRAO)
        Casca.call(servidor)
        true
      end
    end

    def repetido?(servidor, campo)
      servidor.errors.details[campo].any? { |d| d[:error] == :taken }
    end
  end
end
