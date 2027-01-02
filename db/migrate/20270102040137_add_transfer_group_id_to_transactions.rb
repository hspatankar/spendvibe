class AddTransferGroupIdToTransactions < ActiveRecord::Migration[8.1]
  def change
    add_column :transactions, :transfer_group_id, :string
    add_index :transactions, :transfer_group_id
  end
end
