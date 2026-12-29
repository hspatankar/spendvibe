class CreateFinanceSchema < ActiveRecord::Migration[8.1]
  def change
    create_table :banks do |t|
      t.string :name, null: false
      t.string :short_code
      t.string :full_name
      t.string :color_hex, null: false, default: "#2563eb"
      t.boolean :active, null: false, default: true
      t.timestamps
    end
    add_index :banks, :name, unique: true

    create_table :bank_accounts do |t|
      t.references :bank, null: false, foreign_key: true
      t.string :name, null: false
      t.string :sheet_name, null: false
      t.string :account_type, null: false, default: "Savings"
      t.string :account_number_last4, limit: 8
      t.decimal :opening_balance, precision: 14, scale: 2, null: false, default: 0
      t.string :color_hex, null: false, default: "#2563eb"
      t.text :notes
      t.boolean :active, null: false, default: true
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :bank_accounts, :sheet_name, unique: true
    add_index :bank_accounts, %i[bank_id name], unique: true

    create_table :income_types do |t|
      t.string :name, null: false
      t.string :color_hex, null: false, default: "#059669"
      t.string :description
      t.boolean :is_default, null: false, default: false
      t.boolean :active, null: false, default: true
      t.timestamps
    end
    add_index :income_types, :name, unique: true

    create_table :expense_types do |t|
      t.string :name, null: false
      t.string :color_hex, null: false, default: "#e11d48"
      t.decimal :monthly_budget, precision: 14, scale: 2
      t.string :description
      t.boolean :is_default, null: false, default: false
      t.boolean :active, null: false, default: true
      t.timestamps
    end
    add_index :expense_types, :name, unique: true

    create_table :payment_modes do |t|
      t.string :name, null: false
      t.boolean :active, null: false, default: true
      t.timestamps
    end
    add_index :payment_modes, :name, unique: true

    create_table :transactions do |t|
      t.references :bank_account, null: false, foreign_key: true
      t.references :income_type, foreign_key: true
      t.references :expense_type, foreign_key: true
      t.references :payment_mode, foreign_key: true
      t.string :external_uid, null: false
      t.string :tx_type, null: false # income | expense
      t.date :tx_date, null: false
      t.decimal :amount, precision: 14, scale: 2, null: false
      t.string :description, null: false
      t.string :reference_no
      t.text :notes
      t.datetime :synced_at
      t.timestamps
    end
    add_index :transactions, :external_uid, unique: true
    add_index :transactions, %i[bank_account_id tx_date]
    add_index :transactions, :tx_date
    add_index :transactions, :tx_type
    add_index :transactions, :synced_at

    create_table :sync_logs do |t|
      t.references :drive_session, foreign_key: true
      t.string :direction, null: false # push | pull | import | export
      t.string :status, null: false    # success | failed | conflict
      t.integer :records_count, null: false, default: 0
      t.text :summary
      t.string :drive_file_id
      t.timestamps
    end
    add_index :sync_logs, :created_at
  end
end
