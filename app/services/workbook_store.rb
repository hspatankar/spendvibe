# frozen_string_literal: true

# Unified read/write facade over the active .xlsx source of truth.
# - In "drive" mode: ALWAYS pulls from and pushes straight back to Google Drive .xlsx.
# - In "local" mode: reads/writes tmp/workbooks/<session_key>.xlsx (zero DB/cookie financial data).
class WorkbookStore
  def initialize(drive_session)
    @ds = drive_session
  end

  def load
    if @ds.mode == "drive"
      bytes = GoogleDriveService.new(@ds).pull_latest!
      XlsxParser.parse_binary(bytes)
    elsif @ds.mode == "local"
      path = @ds.local_workbook_path
      return empty_workbook unless File.exist?(path)
      XlsxParser.parse_file(path.to_s)
    else
      empty_workbook
    end
  end

  def save(transactions:, opening_balances:, force: false)
    bytes = XlsxBuilder.build(transactions: transactions, opening_balances: opening_balances)
    if @ds.mode == "drive"
      GoogleDriveService.new(@ds).push_workbook!(bytes, force: force)
    elsif @ds.mode == "local"
      File.binwrite(@ds.local_workbook_path, bytes)
    end
    bytes
  end

  def export_binary
    data = load
    XlsxBuilder.build(transactions: data[:transactions], opening_balances: data[:opening_balances])
  end

  def init_blank_local!
    bytes = XlsxBuilder.build(transactions: [], opening_balances: SpendVibeConstants::BANK_NAMES.index_with { 0.0 })
    File.binwrite(@ds.local_workbook_path, bytes)
    @ds.update!(mode: "local", local_file_name: "SpendVibe.xlsx")
  end

  def load_local_upload!(uploaded_file)
    bytes = uploaded_file.read
    parsed = XlsxParser.parse_binary(bytes) # validate before saving
    normalized = XlsxBuilder.build(transactions: parsed[:transactions], opening_balances: parsed[:opening_balances])
    File.binwrite(@ds.local_workbook_path, normalized)
    fname = uploaded_file.original_filename.to_s
    fname = "SpendVibe.xlsx" unless fname.downcase.end_with?(".xlsx")
    @ds.update!(mode: "local", local_file_name: fname)
    parsed
  end

  def self.compute_running_balances(transactions, opening_balances)
    balances = {}
    SpendVibeConstants::BANKS.each do |bank|
      bal = SpendVibeConstants.round_money(opening_balances[bank[:id]] || 0)
      txs = SpendVibeConstants.sort_transactions(transactions.select { |t| t[:bank] == bank[:id] })
      txs.each do |tx|
        delta = tx[:type] == "Income" ? tx[:amount].to_f : -tx[:amount].to_f
        bal = SpendVibeConstants.round_money(bal + delta)
        balances[tx[:id]] = bal
      end
    end
    balances
  end

  def self.empty_workbook
    {
      opening_balances: SpendVibeConstants::BANK_NAMES.index_with { 0.0 },
      transactions: [],
      sheets_found: SpendVibeConstants::BANK_NAMES,
      warnings: []
    }
  end

  private

  def empty_workbook
    self.class.empty_workbook
  end
end
