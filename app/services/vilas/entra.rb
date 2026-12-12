# frozen_string_literal: true

module Vilas
  # Entrar na vila do grupo (L1.7, DD-51) ou do servidor (o resto do DD-138): cria a vila na primeira entrada e o
  # participante, até 5. Quem chama já conferiu que a conta é do dono (`Group#member?`, `Servidor#membro?`). A linha da
  # vila fica travada durante a conta, para duas entradas ao mesmo tempo não passarem do limite.
  #
  # Devolve `[participante, criado?, nil]` ou `[nil, false, erro]`.
  module Entra
    module_function

    def call(user:, group: nil, servidor: nil)
      vila = servidor ? vila_do_servidor(servidor) : vila_do(group)
      vila.with_lock do
        existente = vila.participantes.find_by(user_id: user.id)
        return [existente, false, nil] if existente
        if vila.participantes.count >= Vila::LIMITE_DE_PARTICIPANTES
          return [nil, false, "a vila está cheia (#{Vila::LIMITE_DE_PARTICIPANTES})"]
        end

        [vila.participantes.create!(user: user), true, nil]
      end
    end

    # A primeira entrada cria a vila; quem perder a corrida pelo índice único lê a que o outro criou. A semente do clima
    # (L1.9) é a do mapa do protótipo até o L1.3 sortear uma por vila.
    def vila_do(group)
      Vila.find_or_create_by!(group_id: group.id) do |v|
        v.nome = group.name
        v.semente = MapaBlocos::Casca::SEMENTE_DO_PROTOTIPO
      end
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      Vila.find_by!(group_id: group.id)
    end

    # a do servidor: o nome e a semente do mundo dele (o clima pela semente, L1.9); a casca em blocos dos coletáveis e
    # das fogueiras nasce junto (DD-150)
    def vila_do_servidor(servidor)
      Servidores::Casca.call(servidor)
      Vila.find_or_create_by!(servidor_id: servidor.id) do |v|
        v.nome = servidor.nome
        v.semente = servidor.semente
      end
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      Vila.find_by!(servidor_id: servidor.id)
    end
  end
end
