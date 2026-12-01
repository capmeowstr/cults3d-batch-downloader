<div align="center">
  <h1>Cults3D Batch Downloader</h1>
  <p><strong>Turn a folder of free Cults3D downloads into an organized STL library.</strong></p>
  <p>Windows · PowerShell 5.1 · No installer</p>
  <p>
    <a href="https://github.com/capmeowstr/cults3d-batch-downloader/archive/refs/heads/main.zip"><strong>Download ZIP</strong></a>
    · <a href="#quick-start">Quick start</a>
    · <a href="#supported-files">Supported files</a>
  </p>
  <img src="docs/images/import-results.png" width="856" alt="The Windows importer showing three completed imports and one skipped duplicate">
</div>

## Quick start

1. [Download the project ZIP](https://github.com/capmeowstr/cults3d-batch-downloader/archive/refs/heads/main.zip) and extract it.
2. Save your Cults3D downloads to a single folder, such as `Downloads\Cults3D`.
3. Double-click **Start Importer.cmd**. Choose that folder under **Download folder** and a separate destination under **STL library**.
4. Click **Import folder**. Each imported download gets its own folder in your library. Check the results for files that need attention.

<p align="center">
  <img src="docs/images/select-folders.png" width="856" alt="The Windows importer with example download and library folders selected">
</p>

<details>
<summary>Windows PowerShell blocks the downloaded script</summary>

If you trust the source, right-click the downloaded project ZIP, choose **Properties**, and select **Unblock** if it appears. Extract the ZIP again, then launch the importer. [Microsoft’s guide to running downloaded scripts](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_signing?view=powershell-5.1#run-unsigned-scripts-using-the-remotesigned-policy)

</details>

## Get free models from Cults3D

Sign in and browse the [free listings](https://cults3d.com/en/creations/trending?only_free=true). If a collection offers **Download all**, use it and continue through the cart after checking that each price and the total are zero. For individual listings, select **Download free**, then download the file from the confirmation page. [Cults3D download guide](https://cults3d.com/en/questions) · [Collection download feature](https://cults3d.com/en/pages/logbook-updates-new-features-cults)

## Supported files

| Download | What the importer does |
| --- | --- |
| Standalone `.stl` | Copies the file to your library. |
| `.zip` with STL files | Extracts the STLs and preserves the archive’s subfolders. |
| `.zip` without STL files | Reports **No STL**. |
| Identical download | Skips it using a content hash, even if the filename changed. |
| Incomplete download, unreadable ZIP, or unsupported format such as RAR | Reports the result and continues with the rest of the batch. |

The importer scans the top level of the selected download folder and can extract two ZIPs at once. File processing runs locally.

## Run the checks

Run the following command from the project folder in Windows PowerShell.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\tests\StlImport.Tests.ps1
```

The checks cover standalone STLs, ZIP subfolders, duplicate downloads, corrupt archives, and unsafe archive paths.
