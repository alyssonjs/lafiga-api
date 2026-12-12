class Api::V1::Player::WorldEditsController < ApplicationController
  before_action :authorize_request
  before_action :parse_seed

  def show
    record = WorldEdit.find_by(user_id: @current_user.id, seed: @seed)
    render json: { world_edit: record && payload(record), owner_id: @current_user.id }
  end

  def update
    raw = params.require(:world_edit)
    document = raw.require(:document)
    raise WorldEdits::Save::Invalid, 'Documento inválido.' unless document.is_a?(ActionController::Parameters)

    record = WorldEdits::Save.call(user: @current_user, seed: @seed,
      revision: Integer(raw.fetch(:revision).to_s, 10), document: document.to_unsafe_h)
    render json: { world_edit: payload(record), owner_id: @current_user.id }
  rescue WorldEdits::Save::Conflict
    render json: { errors: 'Este mapa foi alterado em outro navegador. Recarregue e escolha qual versão manter.', conflict: true }, status: :conflict
  rescue WorldEdits::Save::Invalid, ArgumentError, ActionController::ParameterMissing => e
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  private

  def parse_seed
    @seed = Integer(params[:id].to_s, 10)
    raise ArgumentError unless @seed.between?(-2**31, 2**31 - 1)
  rescue ArgumentError
    render json: { errors: 'Semente inválida.' }, status: :unprocessable_entity
  end

  def payload(record)
    { seed: record.seed, revision: record.revision, document: record.document, updated_at: record.updated_at.iso8601(3) }
  end
end
