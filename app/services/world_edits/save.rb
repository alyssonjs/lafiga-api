module WorldEdits
  class Save
    class Conflict < StandardError; end
    class Invalid < StandardError; end

    # as duas camadas como objetos e até 8 MB (também o mapa do servidor, `Servidores::SalvaMapa`)
    def self.documento_valido?(document)
      document.is_a?(Hash) && document['alteracoes'].is_a?(Hash) && document['iluminacao'].is_a?(Hash) &&
        document.to_json.bytesize <= 8.megabytes
    end

    def self.call(user:, seed:, revision:, document:)
      raise Invalid, 'Documento do mapa inválido ou maior que 8 MB.' unless documento_valido?(document)

      WorldEdit.transaction do
        # Serializa também a primeira gravação da mesma semente/conta.
        user.lock!
        record = WorldEdit.find_or_initialize_by(user_id: user.id, seed: seed)
        raise Conflict unless record.revision == revision

        record.document = document
        record.revision += 1
        record.save!
        record
      end
    end
  end
end
