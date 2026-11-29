using FastFood.Ui.System.Tests.PageObjects.SelfServicePos;
using Microsoft.Playwright.Xunit.v3;

namespace FastFood.Ui.System.Tests;

public class ProductsPageTests : PageTest
{
    [Fact]
    public async Task ProductLookup_ShouldWaitForProductsToLoad()
    {
        // Match the SPA: the cart is visible before the product request finishes.
        await Page.SetContentAsync("<div data-testid='shopping-cart'>Your Order</div>");
        var products = new ProductsPage(Page, "https://pos.example/");
        var lookup = products.FindProductIdByDisplayNameAsync("Cheeseburger");

        await Task.Delay(500, TestContext.Current.CancellationToken);
        await Page.SetContentAsync("""
            <div data-testid="shopping-cart">Your Order</div>
            <div data-testid="product-card-cheeseburger" data-product-name="Cheeseburger">
                Cheeseburger
            </div>
            """);

        Assert.Equal("cheeseburger", await lookup);
    }

    [Fact]
    public async Task ProductLookup_ShouldNotTreatCartItemsAsProductCards()
    {
        await Page.SetContentAsync("""
            <div data-testid="cart-item-cheeseburger" data-product-name="Cheeseburger">
                Cheeseburger in cart
            </div>
            <div data-testid="product-card-cheeseburger" data-product-name="Cheeseburger">
                Cheeseburger
            </div>
            """);
        var products = new ProductsPage(Page, "https://pos.example/");

        Assert.Equal("cheeseburger", await products.FindProductIdByDisplayNameAsync("Cheeseburger"));
    }
}
