using System.Diagnostics;
using System.Text;
using Microsoft.Data.Sqlite;

namespace Kanban;

/// <summary>
/// Восстановление базы из копии в <c>backups\</c>.
/// Файл сначала проверяется, затем кладётся рядом и подменяет <c>kanban.db</c> через cmd-скрипт:
/// подмена возможна только когда приложение отпустит файл, поэтому порядок — «закрылись, заменили,
/// запустились заново». Копирование идёт переименованием, чтобы база не осталась недописанной.
/// </summary>
internal static class DbRestore
{
    public const string ScriptName = "restore.cmd";
    public const string StageName = "kanban.restore.db";

    /// <summary>Проверяет, что файл действительно целая база Kanban. Ошибки — через AppException.</summary>
    public static void Validate(string path)
    {
        if (!File.Exists(path)) throw new AppException(404, "Резервная копия не найдена");

        var info = new FileInfo(path);
        if (info.Length < 512) throw new AppException(400, "Файл копии пустой или повреждён");

        // Любая база SQLite начинается с «SQLite format 3\0».
        using (var fs = File.OpenRead(path))
        {
            var head = new byte[16];
            if (fs.Read(head, 0, head.Length) != head.Length ||
                Encoding.ASCII.GetString(head, 0, 15) != "SQLite format 3")
            {
                throw new AppException(400, "Это не файл базы данных — выберите копию kanban-*.db");
            }
        }

        try
        {
            using var conn = new SqliteConnection(new SqliteConnectionStringBuilder
            {
                DataSource = path,
                Mode = SqliteOpenMode.ReadOnly,
                Pooling = false,
            }.ToString());
            conn.Open();

            using (var cmd = conn.CreateCommand())
            {
                cmd.CommandText = "PRAGMA integrity_check;";
                string? result = cmd.ExecuteScalar() as string;
                if (!string.Equals(result, "ok", StringComparison.OrdinalIgnoreCase))
                    throw new AppException(400, "Копия повреждена: проверка целостности не пройдена");
            }

            using (var cmd = conn.CreateCommand())
            {
                cmd.CommandText = "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'boards';";
                if (Convert.ToInt64(cmd.ExecuteScalar() ?? 0) == 0)
                    throw new AppException(400, "В файле нет данных Kanban — это не резервная копия");
            }
        }
        catch (SqliteException ex)
        {
            throw new AppException(400, "Не удалось открыть копию: " + ex.Message);
        }
    }

    /// <summary>
    /// Проверяет копию и сразу кладёт её рядом как kanban.restore.db.
    /// Делать это нужно до любых операций с backups\: уборка старых копий может удалить
    /// выбранный файл (он как раз самый старый), и восстанавливать станет не из чего.
    /// </summary>
    public static void Stage(string appDir, string backupPath)
    {
        Validate(backupPath);

        string stage = Path.Combine(appDir, StageName);
        try { if (File.Exists(stage)) File.Delete(stage); }
        catch (IOException) { throw new AppException(409, "Не удалось подготовить файл — закройте приложение и повторите"); }

        File.Copy(backupPath, stage, true);
    }

    /// <summary>Запускает скрипт, который подменит базу после выхода из приложения, и закрывает приложение.</summary>
    public static void Launch(string appDir, string backupName, Action quit)
    {
        WriteScript(appDir);
        AppLog.Info($"Восстановление базы из {backupName} (текущая сохранена в backups)");

        Process.Start(new ProcessStartInfo("cmd.exe", "/c \"\"" + ScriptName + "\"\"")
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            WorkingDirectory = appDir,
        });

        quit();
    }

    private static void WriteScript(string appDir)
    {
        // move вместо copy: файл не может остаться недописанным, а если базу ещё держит
        // старый процесс — попытка повторяется. Журналы от прежней базы удаляются, иначе
        // SQLite может попытаться «откатить» уже другой файл.
        string content = """
            @echo off
            setlocal
            cd /d "%~dp0"
            set /a tries=0
            :loop
            ping -n 2 127.0.0.1 >nul
            move /y "kanban.restore.db" "kanban.db" >nul 2>&1
            if not errorlevel 1 goto done
            set /a tries+=1
            if %tries% lss 60 goto loop
            exit /b 1
            :done
            del /q "kanban.db-journal" "kanban.db-wal" "kanban.db-shm" >nul 2>&1
            start "" "Kanban.exe"
            (goto) 2>nul & del "%~f0"
            """;

        File.WriteAllText(Path.Combine(appDir, ScriptName), content, new UTF8Encoding(false));
    }

    /// <summary>Убирает хвосты прерванного восстановления при запуске.</summary>
    public static void Cleanup(string appDir)
    {
        foreach (string path in new[]
                 {
                     Path.Combine(appDir, ScriptName),
                     Path.Combine(appDir, StageName),
                 })
        {
            try { if (File.Exists(path)) File.Delete(path); }
            catch (IOException) { /* держит прошлый процесс — удалится в следующий раз */ }
            catch (UnauthorizedAccessException) { }
        }
    }
}
