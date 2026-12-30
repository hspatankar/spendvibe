class CreateYearlyOpeningBalances < ActiveRecord::Migration[8.1]
  def change
    create_table :yearly_opening_balances do |t|
      t.references :bank_account, null: false, foreign_key: true
      t.integer :year, null: false
      t.decimal :opening_balance, precision: 14, scale: 2, null: false, default: 0.0
      t.string :notes

      t.timestamps
    end

    add_index :yearly_opening_balances, [ :bank_account_id, :year ], unique: true
  end
end
