# frozen_string_literal: true

class Mundo
  module Agenda
    # A VOLTA de quem morreu (L1.14; DD-10, RC-09): `Saude::RETORNO_S_REAIS` depois da morte, de pé com os PV cheios e
    # +1 de exaustão (no máximo 5); a fome, a sede e o sono como estavam. O corpo fica onde caiu, com os itens, até ser
    # recolhido ou passar dos 30 min online do dono (`Saude.conta_o_corpo!`).
    #
    # O resultado só depende dos dados (a exaustão na hora da morte, gravada ao marcar) e do PV máximo: reprocessar o
    # devolve igual e não grava nada (plano D11). Só aplica se o sobrevivente ainda está morto DESTA morte.
    #
    # `dados`: `sobrevivente_id`, `morto_em` e `exaustao`.
    module Retorno
      module_function

      def call(evento, _momento)
        dados = evento.dados
        sobrevivente = Sobrevivente.find_by(id: dados['sobrevivente_id'])
        return { 'sobrevivente_id' => dados['sobrevivente_id'], 'morto_em' => dados['morto_em'], 'ignorado' => true } unless sobrevivente

        conta = Sobreviventes::Saude.volta(exaustao: dados['exaustao'].to_i, pv_max: sobrevivente.pv_max)
        if Sobreviventes::Saude.morto?(sobrevivente) && sobrevivente.morto_em == dados['morto_em'].to_i
          Sobreviventes::Saude.volta!(sobrevivente, conta)
          Sobreviventes::Telemetria.grava_do_servidor!(sobrevivente, 'tut_volta',
                                                        minuto: evento.minuto, causa: 'retorno', exaustao: conta['exaustao'])
        end
        { 'sobrevivente_id' => sobrevivente.id, 'morto_em' => dados['morto_em'] }.merge(conta)
      end
    end
  end
end
