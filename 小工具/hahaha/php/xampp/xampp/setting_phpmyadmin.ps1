# Run from PowerShell with XAMPP MariaDB running.
$ErrorActionPreference = 'Stop'
$php = Join-Path $PSScriptRoot 'php\php.exe'
Push-Location -LiteralPath $PSScriptRoot
try {
    @'
<?php
mysqli_report(MYSQLI_REPORT_ERROR | MYSQLI_REPORT_STRICT);
$file = 'phpMyAdmin/config.inc.php';
$source = file_get_contents($file);
require $file;
if ($i !== 1 || $cfg['Servers'][1]['host'] !== '127.0.0.1') {
    throw new RuntimeException('Expected a single local XAMPP server.');
}
$secret = $cfg['blowfish_secret'] ?? '';
if (strlen($secret) !== 32) {
    $secret = base64_encode(random_bytes(24));
}
$settings = [
    '$cfg[\'blowfish_secret\']' => $secret,
    '$cfg[\'Servers\'][$i][\'auth_type\']' => 'cookie',
    '$cfg[\'Servers\'][$i][\'user\']' => '',
    '$cfg[\'Servers\'][$i][\'password\']' => '',
    '$cfg[\'Servers\'][$i][\'AllowNoPassword\']' => false,
];
$updated = $source;
foreach ($settings as $key => $value) {
    $pattern = '~^' . preg_quote($key, '~') . '[ \t]*=[^\r\n]*~m';
    $updated = preg_replace_callback($pattern, fn() => $key . ' = ' . var_export($value, true) . ';', $updated, -1, $count);
    if ($count !== 1) {
        throw new RuntimeException("Unexpected configuration for $key.");
    }
}
token_get_all($updated, TOKEN_PARSE);

// Limit administrative changes to the MariaDB instance in this XAMPP folder.
$admin = new mysqli('127.0.0.1', 'root', '', '', 3306);
$data = realpath($admin->query('SELECT @@datadir')->fetch_row()[0]);
$expected = realpath('mysql/data');
if (!$data || !$expected || strcasecmp($data, $expected) !== 0) {
    throw new RuntimeException('Unexpected MariaDB data directory.');
}

// Verify an existing login first. Never reset an existing user's password.
$connect = fn() => new mysqli('127.0.0.1', 'hahaha', 'hahaha', '', 3306);
try {
    $login = $connect();
} catch (mysqli_sql_exception $e) {
    if ($e->getCode() !== 1045) { throw $e; }
    if ($admin->query("SELECT 1 FROM mysql.user WHERE User='hahaha'")->num_rows) {
        throw new RuntimeException('Existing hahaha account rejected this password. No password changed.');
    }
    $admin->query("CREATE USER 'hahaha'@'localhost' IDENTIFIED BY 'hahaha'");
    $login = $connect();
}
if ($login->query('SELECT CURRENT_USER()')->fetch_row()[0] !== 'hahaha@localhost') {
    throw new RuntimeException('Unexpected MariaDB account. No privileges granted.');
}
$admin->query("GRANT ALL PRIVILEGES ON *.* TO 'hahaha'@'localhost' WITH GRANT OPTION");
// Reconnect to verify the global privileges in a new session.
$login = $connect();
$grants = $login->query('SHOW GRANTS')->fetch_all(MYSQLI_NUM);
if (!preg_grep('/^GRANT ALL PRIVILEGES ON \*\.\* TO .* WITH GRANT OPTION/i', array_column($grants, 0))) {
    throw new RuntimeException('Full privilege verification failed.');
}
echo "Verified hahaha@localhost: ALL PRIVILEGES ON *.* WITH GRANT OPTION", PHP_EOL;
if ($updated !== $source) {
    $backup = 'tmp/phpmyadmin-' . date('Ymd-His') . '-' . bin2hex(random_bytes(4)) . '.bak';
    if (!copy($file, $backup)) { throw new RuntimeException('Backup failed.'); }
    echo "Backup: $backup", PHP_EOL;
    if (file_put_contents($file, $updated, LOCK_EX) !== strlen($updated)) {
        copy($backup, $file);
        throw new RuntimeException('Configuration write failed.');
    }
}
echo "Cookie login enabled. Open http://localhost/phpmyadmin/", PHP_EOL;
'@ | & $php
    if ($LASTEXITCODE -ne 0) { throw 'phpMyAdmin setup failed.' }
} finally {
    Pop-Location
}
