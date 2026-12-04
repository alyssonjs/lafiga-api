# frozen_string_literal: true

module Api
  module V1
    # O ZARAGOD, o assistente do site: POST /api/v1/assistente
    #   { mensagens: [{ role: 'user'|'assistant', content: '...' }, ...], pagina: '/home' }  (o histórico, a A1)
    #   { pergunta: '...' }                                                                 (uma pergunta, a A0)
    # → 201 { resposta: { texto, assinatura, acoes, modelo, uso, restantes_hoje } }. Qualquer usuário logado. A lógica
    # está em `Assistente::Responde`. Cada fala do ZaraGod volta com a `assinatura` dela; sem ela, o servidor a descarta.
    #
    # POST /api/v1/assistente/confirmar { proposta: { acao: 'marca'|'remarca'|'cancela'|'cria_secao'|'edita_secao'|
    #   'cria_pagina'|'edita_pagina'|'desfaz'|'anota'|'atualiza_nota', ... } }
    # → 200 { resultado: { marcada:, cancelada: } }: o clique no "Confirmar" de uma ação proposta no chat. Tudo é
    # revalidado com as permissões de quem clica (`Assistente::AgendaDoUsuario#confirma`).
    # As da Wiki devolvem `versao:` (o id da `WikiVersao`); `{ acao: 'desfaz', versao: <id> }` desfaz aquela versão
    # → { desfeita: {...}, caminho: } (05/12/2026, o "Desfazer" do cartão).
    #
    # GET /api/v1/assistente/mensagens?antes=<id>&limite=20 → 200 { mensagens: [{ id, role, content, assinatura }],
    # tem_mais: } (04/12/2026): a conversa guardada (`AssistenteMensagem`), as últimas antes de `antes`.
    class AssistenteController < ApplicationController
      before_action :authorize_request

      def create
        resposta = Assistente::Responde.call(
          user: @current_user,
          pergunta: assistente_params[:pergunta],
          mensagens: assistente_params[:mensagens],
          pagina: assistente_params[:pagina],
          anexos: assistente_params[:anexos]
        )
        AssistenteMensagem.guarda_a_troca!(@current_user, pergunta_da_troca, resposta)
        json_response({ resposta: resposta }, :created)
      rescue Assistente::Responde::PerguntaInvalida => e
        json_response({ errors: e.message }, :unprocessable_entity)
      rescue Assistente::Responde::LimiteAtingido => e
        json_response({ errors: e.message }, :too_many_requests)
      rescue Assistente::Responde::Recusada => e
        json_response({ errors: e.message }, :unprocessable_entity)
      rescue Assistente::Responde::Indisponivel => e
        json_response({ errors: e.message }, :service_unavailable)
      end

      def mensagens
        json_response(AssistenteMensagem.pagina(@current_user, antes: params[:antes], limite: params[:limite] || AssistenteMensagem::PAGINA))
      end

      def confirmar
        acao = params.dig(:proposta, :acao).to_s
        resultado =
          if Assistente::DadosDoUsuario::ACOES_DO_DIARIO.include?(acao)
            Assistente::DadosDoUsuario.new(@current_user).confirma_diario(diario_params)
          elsif Assistente::WikiDoMestre::ACOES.include?(acao)
            # Os `dados` da página são formato aberto (como no `WikiArticlesController#data_param`): o serviço
            # recorta os campos de topo e só aceita texto ou lista de textos dentro de `dados`.
            Assistente::WikiDoMestre.new(@current_user).confirma(params.require(:proposta).to_unsafe_h)
          else
            Assistente::AgendaDoUsuario.new(@current_user).confirma(proposta_params)
          end
        json_response({ resultado: resultado })
      rescue Assistente::DadosDoUsuario::NaoEncontrado => e
        json_response({ errors: e.message }, :unprocessable_entity)
      end

      private

      # A pergunta nova como o usuário escreveu (a última `user` do histórico), para guardar na conversa.
      def pergunta_da_troca
        ultima = Array(assistente_params[:mensagens]).reverse.find { |m| m[:role].to_s == 'user' }
        texto = (ultima ? ultima[:content] : assistente_params[:pergunta]).to_s.strip
        nomes = Assistente::Anexos.nomes(assistente_params[:anexos])
        nomes.empty? ? texto : "📎 #{nomes.join(', ')}\n\n#{texto}"
      end

      def assistente_params
        params.permit(:pergunta, :pagina, mensagens: %i[role content assinatura], anexos: %i[nome tipo dados ja_enviado])
      end

      def diario_params
        params.require(:proposta).permit(:acao, *Assistente::DadosDoUsuario::CAMPOS_DO_DIARIO)
      end

      def proposta_params
        params.require(:proposta).permit(:acao, :personagem_id, :grupo_id, :sessao_id, :data, :horario, :titulo,
                                         :descricao, :motivo)
      end
    end
  end
end
