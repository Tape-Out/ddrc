<div align="center">

<h1>ddrc</h1>

<a href="https://github.com/Tape-Out/xrspec"><img alt="spec" src="https://img.shields.io/badge/spec-v0.3-2E3440?style=flat-square"></a>
<img alt="lang" src="https://img.shields.io/badge/lang-BSV-4C6A92?style=flat-square">
<img alt="bus" src="https://img.shields.io/badge/bus-flat-5E81AC?style=flat-square">
<a href="LICENSE-MIT"><img alt="MIT" src="https://img.shields.io/badge/MIT-5E81AC?style=flat-square"></a>
<a href="LICENSE-APACHE"><img alt="Apache-2.0" src="https://img.shields.io/badge/Apache--2.0-6D8CB5?style=flat-square"></a>
<a href="LICENSE-MULAN"><img alt="MulanPSL-2.0" src="https://img.shields.io/badge/MulanPSL--2.0-8FC6D6?style=flat-square"></a>

<sub>DFI DDR memory controller with programmable JEDEC timing, periodic auto-refresh, byte-masked writes and optional Hsiao SECDED ECC.</sub>

</div>

<hr>

<h3>Configuration</h3>

<div align="center">
<table>
<tr><th align="center" valign="middle"><small>Knob</small></th><th align="center" valign="middle"><small>Default</small></th><th align="center" valign="middle"><small>Type / Domain</small></th><th align="center" valign="middle"><small>Description</small></th></tr>
<tr><td align="center" valign="middle"><small><code>rowBits</code></small></td><td align="center" valign="middle"><small><code>13</code></small></td><td align="center" valign="middle"><small><code>[12, 14]</code></small></td><td align="center" valign="middle"><small>Parameter rowBits</small></td></tr>
<tr><td align="center" valign="middle"><small><code>colBits</code></small></td><td align="center" valign="middle"><small><code>10</code></small></td><td align="center" valign="middle"><small><code>[8, 10]</code></small></td><td align="center" valign="middle"><small>Parameter colBits</small></td></tr>
<tr><td align="center" valign="middle"><small><code>banks</code></small></td><td align="center" valign="middle"><small><code>8</code></small></td><td align="center" valign="middle"><small><code>[4, 8]</code></small></td><td align="center" valign="middle"><small>Parameter banks</small></td></tr>
<tr><td align="center" valign="middle"><small><code>ecc</code></small></td><td align="center" valign="middle"><small><code>False</code></small></td><td align="center" valign="middle"><small><code>bool</code></small></td><td align="center" valign="middle"><small>Feature toggle ecc</small></td></tr>
<tr><td align="center" valign="middle"><small><code>autoRef</code></small></td><td align="center" valign="middle"><small><code>True</code></small></td><td align="center" valign="middle"><small><code>bool</code></small></td><td align="center" valign="middle"><small>Feature toggle autoRef</small></td></tr>
</table>
</div>

<details>
<summary><sub>Register Map</sub></summary>

<br />

<div align="center">
<table>
<tr><th align="center" valign="middle"><small>Offset</small></th><th align="center" valign="middle"><small>Register</small></th><th align="center" valign="middle"><small>Description</small></th></tr>
<tr><td align="center" valign="middle"><small><code>0x000</code></small></td><td align="center" valign="middle"><small><code>ctrl</code></small></td><td align="center" valign="middle"><small>controller enable, DFI init, IRQ and ECC enable</small></td></tr>
<tr><td align="center" valign="middle"><small><code>0x004</code></small></td><td align="center" valign="middle"><small><code>timing</code></small></td><td align="center" valign="middle"><small>programmable JEDEC timing parameters in clock cycles</small></td></tr>
<tr><td align="center" valign="middle"><small><code>0x008</code></small></td><td align="center" valign="middle"><small><code>trefi</code></small></td><td align="center" valign="middle"><small>auto-refresh interval in clock cycles</small></td></tr>
<tr><td align="center" valign="middle"><small><code>0x00C</code></small></td><td align="center" valign="middle"><small><code>sts</code></small></td><td align="center" valign="middle"><small>controller status and auto-refresh counter</small></td></tr>
<tr><td align="center" valign="middle"><small><code>0x010</code></small></td><td align="center" valign="middle"><small><code>ecc_sts</code></small></td><td align="center" valign="middle"><small>Hsiao ECC correctable and uncorrectable error counts</small></td></tr>
<tr><td align="center" valign="middle"><small><code>0x014</code></small></td><td align="center" valign="middle"><small><code>ecc_inj</code></small></td><td align="center" valign="middle"><small>ECC error injection mask (1=SBE, 3=DBE)</small></td></tr>
<tr><td align="center" valign="middle"><small><code>0x018</code></small></td><td align="center" valign="middle"><small><code>irq_sts</code></small></td><td align="center" valign="middle"><small>W1C interrupt status</small></td></tr>
<tr><td align="center" valign="middle"><small><code>0x01C</code></small></td><td align="center" valign="middle"><small><code>irq_set</code></small></td><td align="center" valign="middle"><small>write 1 to inject software interrupt</small></td></tr>
<tr><td align="center" valign="middle"><small><code>0x0F4</code></small></td><td align="center" valign="middle"><small><code>arch_id</code></small></td><td align="center" valign="middle"><small>architecture identifier</small></td></tr>
<tr><td align="center" valign="middle"><small><code>0x0F8</code></small></td><td align="center" valign="middle"><small><code>cap</code></small></td><td align="center" valign="middle"><small>hardware capability mask</small></td></tr>
<tr><td align="center" valign="middle"><small><code>0x0FC</code></small></td><td align="center" valign="middle"><small><code>version</code></small></td><td align="center" valign="middle"><small>IP version</small></td></tr>
</table>
</div>

</details>

<hr>

<h3>Usage</h3>

```console
$ ran lint ddrc
$ ran test ddrc
$ ran export ddrc -f rdl
```

<hr>

<h3>License</h3>

Licensed under [MIT](LICENSE-MIT), [Apache-2.0](LICENSE-APACHE), or [MulanPSL-2.0](LICENSE-MULAN).
