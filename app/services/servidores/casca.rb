# frozen_string_literal: true

module Servidores
  # A CASCA do mundo do servidor (DD-150, o passo 2b): o `BattleMap` em blocos onde moram os coletáveis e as peças do
  # acampamento (a fogueira) das contas do servidor, como o mapa da vila do grupo (`MapaBlocos::Casca`). Uma por
  # servidor; chamar de novo devolve a que existe. Do tamanho de Argoba (`desenhoDeArgoba.ts`: 1000 × 1000 células), na
  # semente do servidor; o dono do servidor é o dono do mapa, e quem entrou no servidor lê (`BattleMap#readable_by?`).
  #
  # Nasce sem blocos: o chão e as árvores saem da semente no cliente; o bloco nasce vazio quando alguém põe algo nele
  # (`BattleMap#garante_blocos!`).
  module Casca
    module_function

    COLUNAS = 1000
    LINHAS = 1000

    def call(servidor)
      BattleMap.create_or_find_by!(servidor_id: servidor.id) do |mapa|
        mapa.assign_attributes(
          name: servidor.nome.to_s.first(80), user_id: servidor.user_id, map_kind: 'vila', armazenamento: 'blocos',
          cells: [], width: COLUNAS, height: LINHAS, semente: servidor.semente,
        )
      end
    end
  end
end
