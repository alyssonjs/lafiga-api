# frozen_string_literal: true

module Sobreviventes
  # A EDIÇÃO do sobrevivente depois de criado (`design/ui/06-edicao-do-personagem.md` §1): a aparência e os traços pessoais
  # livres; o nome UMA vez nos 7 primeiros dias reais (`nome_mudado_em` marca a troca). Raça, atributos, perícias e
  # antecedente não mudam (não entram aqui). Só o que veio muda: a chave ausente fica como está.
  #
  # Devolve `[sobrevivente, nil]` ou `[nil, erros]` (as mensagens, para o 422).
  module Edita
    module_function

    DIAS_PARA_MUDAR_O_NOME = 7

    def call(sobrevivente:, agora:, nome: nil, aparencia: nil, tracos: nil)
      unless nome.nil?
        novo = nome.to_s.strip
        if novo != sobrevivente.nome
          motivo = motivo_do_nome(sobrevivente, agora)
          return [nil, [motivo]] if motivo

          sobrevivente.nome = novo
          sobrevivente.nome_mudado_em = agora
        end
      end
      sobrevivente.aparencia = Cria.hash_de(aparencia) unless aparencia.nil?
      sobrevivente.tracos_pessoais = Cria.tracos_de(tracos) unless tracos.nil?
      return [nil, sobrevivente.errors.full_messages] unless sobrevivente.save

      [sobrevivente, nil]
    end

    # nil = pode trocar o nome agora
    def motivo_do_nome(sobrevivente, agora)
      return 'o nome já mudou uma vez' if sobrevivente.nome_mudado_em
      return "o nome só muda nos #{DIAS_PARA_MUDAR_O_NOME} primeiros dias" if sobrevivente.created_at < agora - DIAS_PARA_MUDAR_O_NOME.days

      nil
    end
  end
end
