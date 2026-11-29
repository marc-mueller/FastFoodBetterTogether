using Microsoft.Playwright;
using System.Globalization;
using System.Text.RegularExpressions;

namespace FastFood.Ui.System.Tests.PageObjects.SelfServicePos;

/// <summary>
/// Page object for the Self Service POS Products page
/// URL: /products
/// 
/// BEST PRACTICE: This page object encapsulates all UI automation details.
/// Testers use simple methods like AddProduct() and Checkout() without knowing the underlying selectors.
/// Uses dual lookup strategy for robustness:
/// - Product IDs (GUIDs) for stable, unique, translation-independent identification
/// - Display names for test readability and human-friendly assertions
/// 
/// Data attributes on product cards:
/// - data-testid: Uses product.id (GUID) for unique identification
/// - data-product-name: Contains display name for reference/debugging
/// </summary>
public class ProductsPage : BasePage
{
    public ProductsPage(IPage page, string baseUrl) : base(page, baseUrl)
    {
    }

    public override async Task NavigateAsync()
    {
        await Page.GotoAsync($"{BaseUrl}products");
        await Page.WaitForLoadStateAsync(LoadState.NetworkIdle);
    }

    /// <summary>
    /// Adds a product to the shopping cart by its display name.
    /// Testers can use product names they see in the UI without knowing internal IDs.
    /// </summary>
    /// <param name="productName">The display name of the product (e.g., "Cheeseburger")</param>
    /// <param name="quantity">Number of items to add (default: 1)</param>
    public async Task AddProductAsync(string productName, int quantity = 1)
    {
        // Wait for the shopping cart to be visible/ready (indicates page is loaded)
        await Page.GetByTestId("shopping-cart").WaitForAsync(new() { State = WaitForSelectorState.Visible, Timeout = 10000 });
        
        // Get current cart item count before adding
        var initialCount = await GetCartItemCountAsync();
        
        // Find product by display name first
        var productId = await FindProductIdByDisplayNameAsync(productName);
        if (productId == null)
        {
            throw new InvalidOperationException($"Product '{productName}' not found on the products page");
        }
        
        // Adjust quantity if needed
        if (quantity > 1)
        {
            var plusButton = Page.GetByTestId($"increase-quantity-{productId}");
            for (int i = 1; i < quantity; i++)
            {
                await plusButton.ClickAsync();
                await Task.Delay(100, Xunit.TestContext.Current.CancellationToken); // Small delay for UI update
            }
        }

        // Click Add button using product ID
        var addButton = Page.GetByTestId($"add-to-cart-{productId}");
        await addButton.ClickAsync();
        
        // Wait for the cart to update - the cart count should increase
        for (int i = 0; i < 30; i++) // Try for up to 15 seconds
        {
            await Task.Delay(500, Xunit.TestContext.Current.CancellationToken);
            var newCount = await GetCartItemCountAsync();
            if (newCount > initialCount)
            {
                // Cart has been updated!
                return;
            }
        }
        
        // If we get here, cart didn't update - but don't fail, let the test assertion handle it
    }

    /// <summary>
    /// Removes a product from the cart by its display name.
    /// </summary>
    /// <param name="productName">The display name of the product to remove</param>
    public async Task RemoveProductAsync(string productName)
    {
        var cartItems = Page.Locator("[data-testid^='cart-item-'][data-product-id]");
        var count = await cartItems.CountAsync();

        for (var index = 0; index < count; index++)
        {
            var cartItem = cartItems.Nth(index);
            if (await cartItem.GetAttributeAsync("data-product-name") != productName)
            {
                continue;
            }

            var cartItemTestId = await cartItem.GetAttributeAsync("data-testid")
                ?? throw new InvalidOperationException($"Cart item for '{productName}' has no test ID");
            var stableCartItem = Page.GetByTestId(cartItemTestId);
            await stableCartItem.Locator("[data-testid^='remove-item-']").ClickAsync();
            await stableCartItem.WaitForAsync(new() { State = WaitForSelectorState.Detached });
            return;
        }

        throw new InvalidOperationException($"Product '{productName}' was not found in the cart");
    }

    /// <summary>
    /// Gets the current items in the shopping cart.
    /// Useful for verification before checkout.
    /// </summary>
    /// <returns>List of cart items with product details</returns>
    public async Task<List<CartItem>> GetCartItemsAsync()
    {
        // Wait for cart to potentially update - try multiple times
        for (int attempt = 0; attempt < 10; attempt++)
        {
            var items = await TryGetCartItemsAsync();
            if (items.Count > 0)
            {
                return items;
            }
            
            // Wait a bit and try again
            await Page.WaitForTimeoutAsync(500);
        }
        
        // Last attempt
        return await TryGetCartItemsAsync();
    }

    /// <summary>
    /// Gets the current total price of items in the cart.
    /// </summary>
    /// <returns>Total price as decimal</returns>
    public async Task<decimal> GetTotalAsync()
    {
        var totalText = await Page.GetByTestId("cart-total-value").TextContentAsync() ?? "";
        return ParseCurrency(totalText);
    }

    /// <summary>
    /// Checks whether the checkout button is enabled.
    /// Useful for validating business rules (e.g., empty cart cannot be ordered).
    /// </summary>
    /// <returns>True if order button is enabled, false otherwise</returns>
    public async Task<bool> IsCheckoutEnabledAsync()
    {
        var orderButton = Page.GetByTestId("order-button");
        var count = await orderButton.CountAsync();
        return count > 0 && await orderButton.IsEnabledAsync();
    }

    /// <summary>
    /// Proceeds to checkout by clicking the Order button.
    /// Returns an OrderConfirmationPage object representing the next step in the workflow.
    /// </summary>
    /// <returns>OrderConfirmationPage object for order review and payment</returns>
    public async Task<OrderConfirmationPage> CheckoutAsync()
    {
        await Page.GetByTestId("order-button").ClickAsync();
        
        // SPA: Wait for URL to change (no navigation event, just Vue Router)
        await Page.WaitForURLAsync("**/order-confirmation", new() { WaitUntil = WaitUntilState.DOMContentLoaded });
        
        // Wait for order confirmation page to appear
        await Page.GetByTestId("order-confirmation-page").WaitForAsync(new() { State = WaitForSelectorState.Visible, Timeout = 10000 });
        
        return new OrderConfirmationPage(Page, BaseUrl);
    }

    #region Internal Helper Methods

    /// <summary>
    /// Find product ID by display name.
    /// Uses data-product-name attribute for lookup.
    /// </summary>
    internal async Task<string?> FindProductIdByDisplayNameAsync(string productName)
    {
        var productCard = Page.Locator($"[data-testid^='product-card-'][data-product-name='{productName}']").First;
        // The cart renders before fetchProducts completes. Wait for the actual
        // product instead of treating an immediate zero count as a missing item.
        await productCard.WaitForAsync(new() { State = WaitForSelectorState.Visible });
        
        // Extract the product ID from the data-testid attribute
        var testId = await productCard.GetAttributeAsync("data-testid");
        if (testId != null && testId.StartsWith("product-card-"))
        {
            return testId.Substring("product-card-".Length);
        }
        
        return null;
    }

    /// <summary>
    /// Get product display name by product ID.
    /// </summary>
    internal async Task<string?> GetProductNameByIdAsync(string productId)
    {
        var productCard = Page.GetByTestId($"product-card-{productId}");
        if (await productCard.CountAsync() == 0)
        {
            return null;
        }
        
        return await productCard.GetAttributeAsync("data-product-name");
    }

    /// <summary>
    /// Get all available products with their IDs and names.
    /// </summary>
    internal async Task<List<ProductInfo>> GetAvailableProductsAsync()
    {
        var products = new List<ProductInfo>();
        var productCards = Page.Locator("[data-testid^='product-card-']");
        var count = await productCards.CountAsync();
        
        for (int i = 0; i < count; i++)
        {
            var card = productCards.Nth(i);
            var testId = await card.GetAttributeAsync("data-testid");
            var displayName = await card.GetAttributeAsync("data-product-name");
            
            if (testId != null && testId.StartsWith("product-card-") && displayName != null)
            {
                var productId = testId.Substring("product-card-".Length);
                products.Add(new ProductInfo
                {
                    ProductId = productId,
                    DisplayName = displayName
                });
            }
        }
        
        return products;
    }

    private async Task<int> GetCartItemCountAsync()
    {
        // Check if cart is empty
        var emptyCart = await Page.GetByTestId("empty-cart-message").CountAsync();
        if (emptyCart > 0)
        {
            return 0;
        }

        // Count cart items - now using item.id based data-testid
        var cartItems = Page.Locator("[data-testid^='cart-item-'][data-product-id]");
        return await cartItems.CountAsync();
    }

    private async Task<List<CartItem>> TryGetCartItemsAsync()
    {
        var items = new List<CartItem>();
        
        // Check if cart is empty
        var emptyCart = await Page.GetByTestId("empty-cart-message").CountAsync();
        if (emptyCart > 0)
        {
            return items;
        }

        var cartItems = Page.Locator("[data-testid^='cart-item-'][data-product-id]");
        var count = await cartItems.CountAsync();

        for (int i = 0; i < count; i++)
        {
            var cartItem = cartItems.Nth(i);
            var testId = await cartItem.GetAttributeAsync("data-testid");
            if (testId == null)
            {
                continue;
            }

            var itemId = testId["cart-item-".Length..];
            var productId = await cartItem.GetAttributeAsync("data-product-id");
            var productName = await cartItem.GetAttributeAsync("data-product-name") ?? "";
            var quantityText = await cartItem.GetByTestId($"cart-item-text-{itemId}").TextContentAsync() ?? "";
            var totalText = await cartItem.GetByTestId($"cart-item-price-{itemId}").TextContentAsync() ?? "";
            var quantityMatch = Regex.Match(quantityText, @"\d+");

            if (!quantityMatch.Success || string.IsNullOrWhiteSpace(productName))
            {
                continue;
            }

            var quantity = int.Parse(quantityMatch.Value, CultureInfo.InvariantCulture);
            var totalPrice = ParseCurrency(totalText);
            items.Add(new CartItem
            {
                ProductId = productId,
                ProductName = productName.Trim(),
                Quantity = quantity,
                UnitPrice = quantity > 0 ? totalPrice / quantity : 0,
                TotalPrice = totalPrice
            });
        }

        return items;
    }

    private static decimal ParseCurrency(string value)
    {
        var match = Regex.Match(value, @"-?\$?\s*([0-9]+(?:\.[0-9]+)?)");
        return match.Success
            ? decimal.Parse(match.Groups[1].Value, CultureInfo.InvariantCulture)
            : 0;
    }

    #endregion
}

/// <summary>
/// Product information for lookup and reference
/// </summary>
public class ProductInfo
{
    public string ProductId { get; set; } = string.Empty;
    public string DisplayName { get; set; } = string.Empty;
}

public class CartItem
{
    public string? ProductId { get; set; }
    public string ProductName { get; set; } = string.Empty;
    public int Quantity { get; set; }
    public decimal UnitPrice { get; set; }
    public decimal TotalPrice { get; set; }
}
