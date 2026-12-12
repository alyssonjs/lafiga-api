# frozen_string_literal: true

module Api
  module V1
    module Admin
      # O ZaraGod ajudando a escrever um artigo da wiki (DM, Admin ou Editor, os mesmos que editam a wiki):
      #   POST /api/v1/admin/assistente/wiki
      #     { mensagens: [{ role, content }], conteudo: '# Título...', secao: 'reinos', titulo: 'Reinos' }
      # → 201 { resposta: { comentario, artigo (o Markdown inteiro ou null), incompleto, modelo, restantes_hoje } }
      # Nada é gravado no artigo: o front mostra a proposta. A lógica está em `Assistente::RedigeWiki`.
      class AssistenteWikiController < ApplicationController
        before_action :authorize_content_editor

        def create
          resposta = Assistente::RedigeWiki.call(
            user: @current_user,
            mensagens: wiki_params[:mensagens],
            conteudo: wiki_params[:conteudo],
            secao: wiki_params[:secao],
            titulo: wiki_params[:titulo]
          )
          json_response({ resposta: resposta.slice(:comentario, :artigo, :incompleto, :modelo, :restantes_hoje) },
                        :created)
        rescue Assistente::Responde::PerguntaInvalida, Assistente::Responde::Recusada => e
          json_response({ errors: e.message }, :unprocessable_entity)
        rescue Assistente::Responde::LimiteAtingido => e
          json_response({ errors: e.message }, :too_many_requests)
        rescue Assistente::Responde::Indisponivel => e
          json_response({ errors: e.message }, :service_unavailable)
        end

        private

        def wiki_params
          params.permit(:conteudo, :secao, :titulo, mensagens: %i[role content])
        end
      end
    end
  end
end
