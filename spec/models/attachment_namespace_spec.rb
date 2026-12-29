# frozen_string_literal: true

require "rails_helper"

class HostFile < ActiveRecord::Base
  belongs_to :folder, class_name: "DocumentFolder", inverse_of: :attachments
end

class DocumentFolder < ActiveRecord::Base
  self.table_name = "departments"

  has_many :attachments, class_name: "HostFile", foreign_key: :folder_id, inverse_of: :folder, dependent: :destroy
  accepts_nested_attributes_for :attachments

  def self.attachment_callback
    :host
  end

  accounting_attachable
end

RSpec.describe "Accounting attachment ownership" do
  it "keeps the host's files, nested writer and callback independent" do
    folder = DocumentFolder.new(attachments_attributes: [{filename: "contract.pdf"}])
    evidence = folder.build_accounting_attachment(metadata: {note: "Approval"})
    expect(evidence).to be_an_instance_of(Accounting::Attachment)
    expect(evidence.owner).to equal(folder)
    expect(DocumentFolder.attachment_callback).to eq(:host)
    expect(DocumentFolder.nested_attributes_options[:attachments][:allow_destroy]).to be(false)
    folder.save!

    loaded = DocumentFolder.includes(:attachments, :accounting_attachments).find(folder.id)
    expect(loaded.attachments.first.filename).to eq("contract.pdf")
    expect(loaded.accounting_attachments).to contain_exactly(evidence)
    loaded.update!(accounting_attachments_attributes: [{id: evidence.id, _destroy: true}])
    expect(loaded.accounting_attachments.reload).to be_empty
    expect(loaded.attachments.reload.size).to eq(1)
    loaded.attachments.clear
    expect(HostFile.count).to be_zero
  end

  it "leaves unqualified attachment names free on a host without files" do
    expect(CostCentre.reflect_on_association(:attachments)).to be_nil
    expect(CostCentre.new).not_to respond_to(:attachments_attributes=)
    expect(CostCentre).not_to respond_to(:attachment_callback)
    expect(CostCentre).to respond_to(:accounting_attachment_callback)
  end
end
