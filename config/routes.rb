# frozen_string_literal: true

Accounting::Engine.routes.draw do
  case ::Accounting.config.enabled_api
  when :grape
    mount ::Accounting::Grape::Base.draw(entities: true, references: true, amount_references: true, consumers: true, attachables: true, attachment_targets: true) => "/"
  when :action_controller
    concern :book_readers do
      resources :entries, :book_accounts, :statements, only: %i[index show]
    end

    scope "books/:book_id" do
      concerns :book_readers
    end
    scope "entities/:entity_type/:entity_id", as: :entity do
      resources :books, only: %i[index show] do
        scope module: :entity do
          concerns :book_readers
        end
      end
    end
    scope "consumers/:consumer_type/:consumer_id", as: :consumer, module: :consumer do
      resources :statements, only: %i[index show]
    end
    scope "references/:reference_type/:reference_id", as: :reference, module: :reference do
      resources :entries, only: %i[index show]
    end
    scope "amount_references/:amount_reference_type/:amount_reference_id", as: :amount_reference do
      resources :amounts, only: %i[index show]
    end
    scope "attachment_targets/:attachment_target_type/:attachment_target_id",
          as: :attachment_target, module: :attachment_target do
      resources :attachments, only: %i[index show]
    end
    scope "attachables/:attachable_type/:attachable_id", as: :attachable do
      resources :attachments, only: %i[index show]
    end
  end
end
