# frozen_string_literal: true

class WorkbooksController < ApplicationController
  def create_blank
    workbook_store.init_blank_local!
    redirect_to root_path, notice: "Started a blank 4-sheet workbook (Summary, SBI, HDFC, Janata Sahakari)."
  end

  def open_local
    file = params[:file]
    if file.blank?
      return redirect_to root_path, alert: "Choose an .xlsx file to open."
    end
    unless file.original_filename.to_s.downcase.end_with?(".xlsx")
      return redirect_to root_path, alert: "Please upload a valid .xlsx workbook."
    end

    parsed = workbook_store.load_local_upload!(file)
    redirect_to root_path, notice: "Loaded #{parsed[:transactions].size} entries from #{file.original_filename}."
  rescue StandardError => e
    redirect_to root_path, alert: "Could not read .xlsx file: #{e.message}"
  end
end
