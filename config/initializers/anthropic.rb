# frozen_string_literal: true

# O SDK da Anthropic (o assistente de regras, `Assistente::Responde`) no Rails 6.0.
#
# Ao carregar, o SDK percorre `BaseModel.subclasses`. O ActiveSupport 6.0 troca o `Class#subclasses` nativo por um
# que compara cada classe com `==` — e os models do SDK redefinem `==` (comparam os campos, resolvendo constantes que
# ainda não existem nesse momento): `NameError: uninitialized constant Anthropic::Beta` no boot. Por isso a gem é
# `require: false` e entra aqui com um `subclasses` de mesma semântica (as filhas diretas) que compara pela
# identidade; o do ActiveSupport volta logo depois.
class Class
  alias_method :__subclasses_do_active_support, :subclasses

  def subclasses
    ObjectSpace.each_object(singleton_class).select { |k| !k.singleton_class? && k.superclass.equal?(self) }
  end
end

begin
  require 'anthropic'
ensure
  class Class
    alias_method :subclasses, :__subclasses_do_active_support
    remove_method :__subclasses_do_active_support
  end
end
