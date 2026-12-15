# frozen_string_literal: true

module Servidores
  # O DELTA DO MAPA (estudo "Dimraeth - Rede e multiplayer", M-12): o que mudou entre duas revisões do documento do mapa
  # do servidor, para o `mapa_mudou` levar e as outras telas não relerem o documento inteiro (até 8 MB) a cada gravação.
  #
  # Por chave de `alteracoes` (e a `iluminacao` inteira): igual → nada; uma lista de itens com `id` (ou de textos, como a
  # `removidas`) → `{ lista: { tira, troca, poe } }`; o resto → `{ valor }` (ou `{ apaga: true }`). O delta é EXATO por
  # construção: a lista nova tem de ser a velha sem os tirados, com os trocados no lugar e os novos no fim; se a ordem não
  # fecha assim, a chave vai inteira (`valor`). Grande demais (`BYTES_MAXIMOS`) → nil: o cliente relê pelo GET.
  module DeltaDoMapa
    BYTES_MAXIMOS = 64 * 1024

    module_function

    def call(antes, depois)
      antes = normal(antes)
      depois = normal(depois)
      delta = { 'alteracoes' => {} }
      a = antes['alteracoes'].is_a?(Hash) ? antes['alteracoes'] : {}
      b = depois['alteracoes'].is_a?(Hash) ? depois['alteracoes'] : {}
      (a.keys | b.keys).each do |chave|
        next if a[chave] == b[chave]

        delta['alteracoes'][chave] = op(a, b, chave)
      end
      delta['iluminacao'] = depois['iluminacao'] unless antes['iluminacao'] == depois['iluminacao']
      delta.to_json.bytesize <= BYTES_MAXIMOS ? delta : nil
    end

    def op(a, b, chave)
      return { 'apaga' => true } unless b.key?(chave)

      lista = a[chave].is_a?(Array) && b[chave].is_a?(Array) ? op_da_lista(a[chave], b[chave]) : nil
      lista ? { 'lista' => lista } : { 'valor' => b[chave] }
    end

    def op_da_lista(velha, nova)
      id = id_da_lista(velha + nova)
      return nil unless id

      ids_novos = nova.map(&id)
      return nil unless ids_novos.uniq.size == ids_novos.size && velha.map(&id).uniq.size == velha.size

      ficam = velha.select { |x| ids_novos.include?(id.(x)) }
      return nil unless nova.first(ficam.size).map(&id) == ficam.map(&id)

      { 'tira' => (velha - ficam).map(&id),
        'troca' => nova.first(ficam.size).each_with_index.reject { |x, i| x == ficam[i] }.map(&:first),
        'poe' => nova.drop(ficam.size) }
    end

    # a lista de textos (o id é o texto) ou de itens com `id` texto; outra coisa não tem delta
    def id_da_lista(itens)
      return ->(x) { x } if itens.all?(String)
      return ->(x) { x['id'] } if itens.all? { |x| x.is_a?(Hash) && x['id'].is_a?(String) }

      nil
    end

    def normal(doc)
      d = doc.respond_to?(:to_unsafe_h) ? doc.to_unsafe_h : doc
      d = JSON.parse(d.to_json)
      d.is_a?(Hash) ? d : {}
    end
  end
end
